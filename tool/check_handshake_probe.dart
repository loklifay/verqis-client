// Checks the handshake probe against a real AmneziaWG peer.
//
//   dart run tool/check_handshake_probe.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/wireguard_keys.dart';
import 'package:verqis_client/data/tunnel/handshake_probe.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';

const Map<String, Map<String, Object?>> cases = <String, Map<String, Object?>>{
  'plain wireguard': <String, Object?>{},
  'junk and magic headers': <String, Object?>{
    ConfigKeys.junkPacketCount: '3',
    ConfigKeys.junkPacketMinSize: '40',
    ConfigKeys.junkPacketMaxSize: '70',
    ConfigKeys.initPacketJunkSize: '15',
    ConfigKeys.responsePacketJunkSize: '20',
    ConfigKeys.cookieReplyPacketJunkSize: '25',
    ConfigKeys.transportPacketJunkSize: '13',
    ConfigKeys.initPacketMagicHeader: '1148771549',
    ConfigKeys.responsePacketMagicHeader: '1301428841',
    ConfigKeys.underloadPacketMagicHeader: '1975613182',
    ConfigKeys.transportPacketMagicHeader: '1567814679',
  },
  'signatures and header protection': <String, Object?>{
    ConfigKeys.junkPacketCount: '2',
    ConfigKeys.junkPacketMinSize: '30',
    ConfigKeys.junkPacketMaxSize: '60',
    // Every junk prefix must clear the 12-byte header protection nonce.
    ConfigKeys.initPacketJunkSize: '16',
    ConfigKeys.responsePacketJunkSize: '18',
    ConfigKeys.cookieReplyPacketJunkSize: '14',
    ConfigKeys.transportPacketJunkSize: '13',
    ConfigKeys.initPacketMagicHeader: '1148771549',
    ConfigKeys.responsePacketMagicHeader: '1301428841',
    ConfigKeys.underloadPacketMagicHeader: '1975613182',
    ConfigKeys.transportPacketMagicHeader: '1567814679',
    ConfigKeys.specialJunk1: '<b 0x16030100><r 20><rd 4><rc 6><t>',
    ConfigKeys.specialJunk2: '<r 32>',
  },
};

const List<String> uapiDeviceKeys = <String>[
  ConfigKeys.junkPacketCount,
  ConfigKeys.junkPacketMinSize,
  ConfigKeys.junkPacketMaxSize,
  ConfigKeys.initPacketJunkSize,
  ConfigKeys.responsePacketJunkSize,
  ConfigKeys.cookieReplyPacketJunkSize,
  ConfigKeys.transportPacketJunkSize,
  ConfigKeys.initPacketMagicHeader,
  ConfigKeys.responsePacketMagicHeader,
  ConfigKeys.underloadPacketMagicHeader,
  ConfigKeys.transportPacketMagicHeader,
  ConfigKeys.specialJunk1,
  ConfigKeys.specialJunk2,
  ConfigKeys.specialJunk3,
  ConfigKeys.specialJunk4,
  ConfigKeys.specialJunk5,
];

Future<void> main() async {
  final peer = await _buildPeer();
  if (peer == null) {
    stderr.writeln('Could not build the peer. Is Go on PATH?');
    exitCode = 1;
    return;
  }

  final server = await generateWireGuardKeyPair();
  final client = await generateWireGuardKeyPair();
  final preshared = (await generateWireGuardKeyPair()).privateKey;
  final stranger = await generateWireGuardKeyPair();

  var failures = 0;
  for (final entry in cases.entries) {
    final parameters = <String, Object?>{
      ...entry.value,
      if (entry.key.contains('header protection'))
        ConfigKeys.headerProtectionKey:
            (await generateWireGuardKeyPair()).privateKey,
    };
    final obfuscation = AwgObfuscation.fromConfig(parameters);

    final process = await Process.start(peer, <String>[
      _writeUapi(parameters, server.privateKey, client.publicKey, preshared),
    ]);
    unawaited(process.stderr.drain<void>());
    final port = await _listenPort(process);
    if (port == null) {
      stdout.writeln('FAIL  ${entry.key}: the peer did not come up');
      failures++;
      process.kill();
      continue;
    }

    final answer = await runHandshakeProbe(
      host: '127.0.0.1',
      port: port,
      clientPrivateKey: client.privateKey,
      serverPublicKey: server.publicKey,
      presharedKey: preshared,
      obfuscation: obfuscation,
      timeout: const Duration(seconds: 3),
    );
    final toStranger = await runHandshakeProbe(
      host: '127.0.0.1',
      port: port,
      clientPrivateKey: client.privateKey,
      serverPublicKey: stranger.publicKey,
      presharedKey: preshared,
      obfuscation: obfuscation,
      timeout: const Duration(seconds: 2),
    );
    process.kill();

    final answered = answer is ProbeAnswered;
    final refused = toStranger is! ProbeAnswered;
    if (!answered || !refused) failures++;
    stdout.writeln(
      '${answered && refused ? "ok  " : "FAIL"}  ${entry.key}: '
      '${answered ? "${answer.roundTrip.inMilliseconds} ms" : "no answer"}, '
      'stranger ${refused ? "refused" : "ANSWERED"}',
    );
  }

  exitCode = failures == 0 ? 0 : 1;
}

Future<String?> _buildPeer() async {
  final binary =
      '${Directory.systemTemp.path}/verqis_handshake_peer'
      '${Platform.isWindows ? ".exe" : ""}';
  final build = await Process.run('go', <String>[
    'build',
    '-o',
    binary,
    '.',
  ], workingDirectory: 'tool/handshake_peer');
  if (build.exitCode != 0) {
    stderr.writeln(build.stderr);
    return null;
  }
  return binary;
}

String _writeUapi(
  Map<String, Object?> parameters,
  String serverPrivateKey,
  String clientPublicKey,
  String presharedKey,
) {
  final uapi = StringBuffer()
    ..writeln('private_key=${_hex(serverPrivateKey)}')
    ..writeln('listen_port=0');
  for (final key in uapiDeviceKeys) {
    if (parameters[key] case final String value) {
      uapi.writeln('${key.toLowerCase()}=$value');
    }
  }
  if (parameters[ConfigKeys.headerProtectionKey] case final String key) {
    uapi.writeln('header_protection_key=${_hex(key)}');
  }
  uapi
    ..writeln('public_key=${_hex(clientPublicKey)}')
    ..writeln('preshared_key=${_hex(presharedKey)}')
    ..writeln('allowed_ip=10.9.0.2/32');

  final file = File('${Directory.systemTemp.path}/verqis_handshake_peer.conf')
    ..writeAsStringSync(uapi.toString());
  return file.path;
}

Future<int?> _listenPort(Process process) async {
  final lines = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  await for (final line in lines) {
    if (line.startsWith('listen_port=')) {
      return int.tryParse(line.substring('listen_port='.length).trim());
    }
  }
  return null;
}

String _hex(String base64Key) => base64
    .decode(base64Key)
    .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
    .join();
