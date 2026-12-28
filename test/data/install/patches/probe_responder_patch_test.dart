@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/awg_mimicry.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/patches/probe_responder_patch.dart';
import 'package:verqis_client/data/install/patches/probe_responder_source.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

ServerPatchContext _context(
  FakeSshSession session, {
  AwgMimicry mimicry = AwgMimicry.stunBinding,
  String port = '51820',
}) {
  final server = <String, Object?>{
    ConfigKeys.port: port,
    if (mimicry != AwgMimicry.none)
      ...buildSignaturePackets(mimicry, random: Random(3)),
  };
  return ServerPatchContext(
    session: session,
    container: ContainerConfig(
      containerName: DockerContainer.awg2.wireName,
      protocolConfig: OpaqueProtocolConfig(
        server: server,
        client: const {},
        protocolName: DockerContainer.awg2.protocol.wireName,
      ),
    ),
    docker: DockerContainer.awg2,
  );
}

FakeSshSession _redirectable() =>
    FakeSshSession()..answer('verqis-probe-test', stdout: 'redirectable\n');

void main() {
  const patch = ProbeResponderPatch();

  group('refusing where there is nothing to do', () {
    test('a tunnel that mimics nothing has no probe to answer', () async {
      final check = await patch.precheck(
        _context(_redirectable(), mimicry: AwgMimicry.none),
      );
      expect(check.blocked, PatchFailureReason.probeResponderNoProfile);
    });

    test('a tls profile is a shape with no UDP answer', () async {
      final check = await patch.precheck(
        _context(_redirectable(), mimicry: AwgMimicry.tlsClientHello),
      );
      expect(check.blocked, PatchFailureReason.probeResponderNoProfile);
    });

    test('a firewall that cannot match or redirect is refused', () async {
      final check = await patch.precheck(_context(FakeSshSession()));
      expect(check.blocked, PatchFailureReason.probeResponderUnavailable);
    });

    test('a mimicking tunnel on a capable firewall is ready', () async {
      final check = await patch.precheck(_context(_redirectable()));
      expect(check.canApply, isTrue);
    });
  });

  group('the hook it lays down', () {
    test('redirects the obfuscation port by the profile signature', () async {
      final applied = await patch.apply(
        _context(_redirectable(), mimicry: AwgMimicry.quicInitial, port: '443'),
      );
      final hook = applied.containerHook;

      expect(hook, contains('--dport 443'));
      // The QUIC version field, anchored at the packet offset it sits at.
      expect(hook, contains("--from 29 --to 33 --hex-string '|00000001|'"));
      expect(hook, contains('-j REDIRECT --to-ports 9993'));
      expect(hook, contains('verqis-probe:amnezia-awg2:'));
      expect(
        hook,
        contains('python3 /opt/verqis/probe-responder.py 9993 quic'),
      );
    });

    test('carries the responder as base64, not inline', () async {
      final applied = await patch.apply(_context(_redirectable()));
      final encoded = base64.encode(utf8.encode(probeResponderSource));
      expect(applied.containerHook, contains("echo '$encoded' | base64 -d"));
    });

    test('removal drops the rule and stops the responder', () async {
      final session = _redirectable();
      await patch.remove(_context(session));
      final script = session.scripts.single;
      expect(script, contains("drop_tagged nat PREROUTING 'verqis-probe:"));
      expect(
        script,
        contains('kill "\$(cat /opt/verqis/probe-responder.pid)"'),
      );
    });
  });

  group('the responder itself', () {
    final String? python = _python();

    test(
      'answers each probe it is told to, and nothing else',
      () async {
        final script = File(
          '${Directory.systemTemp.createTempSync('probe-responder').path}'
          '/probe-responder.py',
        )..writeAsStringSync(probeResponderSource);
        addTearDown(() => script.parent.deleteSync(recursive: true));

        for (final (kind, probe, expectReply) in _probes()) {
          final port = await _freePort();
          final process = await Process.start(python!, [
            script.path,
            '$port',
            kind,
          ]);
          addTearDown(process.kill);
          if (!expectReply) {
            final ready = await _exchange(
              port,
              _probes().firstWhere((entry) => entry.$1 == kind && entry.$3).$2,
              window: _startUp,
            );
            expect(
              ready,
              isNotNull,
              reason:
                  'the responder for $kind never came up, so its silence '
                  'toward junk would mean nothing',
            );
          }
          final reply = await _exchange(
            port,
            probe,
            window: expectReply ? _startUp : const Duration(seconds: 1),
          );
          if (expectReply) {
            expect(reply, isNotNull, reason: '$kind was not answered');
            expect(reply, isNotEmpty, reason: '$kind answered empty');
            expect(
              reply!.length,
              lessThanOrEqualTo(probe.length),
              reason: '$kind answered larger than it was asked',
            );
          } else {
            expect(reply, isNull, reason: 'junk for $kind was answered');
          }
          process.kill();
        }
      },
      skip: python == null ? 'no python on this machine' : null,
      timeout: Timeout(_startUp * 5),
    );
  });
}

const Duration _startUp = Duration(minutes: 1);

String? _python() {
  for (final candidate in ['python3', 'python']) {
    try {
      if (Process.runSync(candidate, ['--version']).exitCode == 0) {
        return candidate;
      }
    } on ProcessException {
      continue;
    }
  }
  return null;
}

Future<int> _freePort() async {
  final socket = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  socket.close();
  return port;
}

/// Sends [probe] to the responder and returns its reply, or null if none comes
/// within [window]: the responder says nothing when it is ready, and a cold
/// Python on a CI runner takes seconds to bind.
Future<List<int>?> _exchange(
  int port,
  List<int> probe, {
  Duration window = const Duration(seconds: 1),
}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  final completer = Completer<List<int>?>();
  socket.listen((event) {
    if (event == RawSocketEvent.read && !completer.isCompleted) {
      final datagram = socket.receive();
      if (datagram != null) completer.complete(datagram.data);
    }
  });

  final until = DateTime.now().add(window);
  while (!completer.isCompleted && DateTime.now().isBefore(until)) {
    socket.send(probe, InternetAddress.loopbackIPv4, port);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final reply = completer.isCompleted
      ? await completer.future
      : await completer.future.timeout(
          const Duration(milliseconds: 200),
          onTimeout: () => null,
        );
  socket.close();
  return reply;
}

List<(String, List<int>, bool)> _probes() {
  Uint8List bytes(List<int> values) => Uint8List.fromList(values);

  final dns =
      bytes([0x12, 0x34, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]) +
      utf8.encode('\u0003www\u0007example\u0003com') +
      bytes([0x00, 0, 1, 0, 1]);
  final stun =
      bytes([0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xa4, 0x42]) +
      List<int>.filled(12, 0) +
      List<int>.filled(16, 0);
  final quic =
      bytes([0xc3, 0x00, 0x00, 0x00, 0x01, 0x08]) +
      List<int>.filled(8, 0xaa) +
      bytes([0x04]) +
      List<int>.filled(4, 0xbb) +
      List<int>.filled(1200, 0);
  final dtls =
      bytes([0x16, 0xfe, 0xfd, 0, 0, 0, 0, 0, 0, 0, 1]) +
      List<int>.filled(60, 0);
  final sip = utf8.encode(
    'OPTIONS sip:example.com SIP/2.0\r\n'
    'Via: SIP/2.0/UDP example.com:5060;branch=z9hG4bKabc\r\n'
    'To: <sip:example.com>\r\n'
    'From: <sip:example.com>;tag=ab\r\n'
    'Call-ID: abc@example.com\r\n'
    'CSeq: 1 OPTIONS\r\n'
    'Content-Length: 0\r\n\r\n',
  );

  return [
    ('dns', dns, true),
    ('stun', stun, true),
    ('quic', quic, true),
    ('dtls', dtls, true),
    ('sip', sip, true),
    ('quic', bytes([0x01, 0x02, 0x03]), false),
  ];
}
