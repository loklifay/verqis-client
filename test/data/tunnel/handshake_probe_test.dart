import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/wireguard_keys.dart';
import 'package:verqis_client/data/tunnel/handshake_probe.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/noise_handshake.dart';

/// The AmneziaWG parameters of a server that obfuscates everything it can.
const Map<String, Object?> _obfuscated = <String, Object?>{
  ConfigKeys.junkPacketCount: '3',
  ConfigKeys.junkPacketMinSize: '40',
  ConfigKeys.junkPacketMaxSize: '70',
  ConfigKeys.initPacketJunkSize: '15',
  ConfigKeys.responsePacketJunkSize: '20',
  ConfigKeys.cookieReplyPacketJunkSize: '25',
  ConfigKeys.initPacketMagicHeader: '1148771549',
  ConfigKeys.responsePacketMagicHeader: '1301428841',
  ConfigKeys.underloadPacketMagicHeader: '1975613182',
  ConfigKeys.specialJunk1: '<b 0x16030100><r 20>',
  ConfigKeys.specialJunk2: '<rd 8>',
};

void main() {
  group('the parameters a config carries', () {
    test('a magic header is one number or a range', () {
      expect(AwgHeaderRange.parse('4', 1).pick(_fixed), 4);
      expect(AwgHeaderRange.parse('10-12', 1).contains(11), isTrue);
      expect(AwgHeaderRange.parse('10-12', 1).contains(13), isFalse);
      expect(
        AwgHeaderRange.parse('12-10', 1).pick(_fixed),
        1,
        reason: 'a range that runs backwards is not a range',
      );
      expect(AwgHeaderRange.parse(null, 2).pick(_fixed), 2);
    });

    test('the wire names are read as they are spelled', () {
      final obfuscation = AwgObfuscation.fromConfig(_obfuscated);

      expect(obfuscation.junkCount, 3);
      expect(obfuscation.initiationJunk, 15);
      expect(obfuscation.responseJunk, 20);
      expect(obfuscation.cookieJunk, 25);
      expect(obfuscation.signatures, hasLength(2));
      expect(obfuscation.initiationHeader.pick(_fixed), 1148771549);
      expect(obfuscation.protectsHeaders, isFalse);
    });

    test('plain WireGuard is the same parameters with nothing set', () {
      const obfuscation = AwgObfuscation();

      expect(obfuscation.junkCount, 0);
      expect(obfuscation.initiationHeader.pick(_fixed), messageTypeInitiation);
      expect(obfuscation.responseHeader.pick(_fixed), messageTypeResponse);
      expect(obfuscation.protectsHeaders, isFalse);
    });

    test('header protection needs a junk prefix long enough for its nonce', () {
      final short = AwgObfuscation.fromConfig(<String, Object?>{
        ..._obfuscated,
        ConfigKeys.initPacketJunkSize: '8',
        ConfigKeys.headerProtectionKey: _someKey,
      });
      final long = AwgObfuscation.fromConfig(<String, Object?>{
        ..._obfuscated,
        ConfigKeys.initPacketJunkSize: '16',
        ConfigKeys.headerProtectionKey: _someKey,
      });

      expect(short.protectsHeaders, isFalse);
      expect(long.protectsHeaders, isTrue);
    });

    test('a key that is not 32 bytes is no key at all', () {
      final obfuscation = AwgObfuscation.fromConfig(<String, Object?>{
        ConfigKeys.headerProtectionKey: 'not base64',
      });

      expect(obfuscation.headerProtectionKey, isNull);
    });
  });

  group('what the probe puts on the wire', () {
    late RawDatagramSocket peer;
    late List<Uint8List> received;

    setUp(() async {
      peer = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      received = <Uint8List>[];
      peer.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = peer.receive();
        if (datagram != null) received.add(datagram.data);
      });
    });

    tearDown(() => peer.close());

    test('plain WireGuard is one datagram of 148 bytes', () async {
      await _probeAgainst(peer.port);

      expect(received, isNotEmpty);
      expect(received.first, hasLength(initiationLength));
    });

    test('the signature packets come first, then the junk, then the initiation', () async {
      await _probeAgainst(
        peer.port,
        obfuscation: AwgObfuscation.fromConfig(_obfuscated),
      );

      // Signatures, junk, then the initiation: `SendHandshakeInitiation` order.
      expect(received.length, greaterThanOrEqualTo(6));
      expect(received[0], hasLength(24), reason: '<b 0x16030100><r 20>');
      expect(received[1], hasLength(8), reason: '<rd 8>');
      for (final junk in received.sublist(2, 5)) {
        expect(junk.length, inInclusiveRange(40, 69));
      }
      expect(received[5], hasLength(15 + initiationLength));
      expect(readLittleEndian32(received[5], 15), 1148771549);
    });

    test('a dropped datagram is retried once, not given up on', () async {
      await _probeAgainst(peer.port, timeout: const Duration(seconds: 1));

      expect(
        received.length,
        2,
        reason: 'the initiation and one retransmit at half the timeout',
      );
    });
  });

  group('what the probe answers', () {
    test('a peer that says nothing is silent, not dead', () async {
      final peer = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(peer.close);

      expect(await _probeAgainst(peer.port), isA<ProbeSilence>());
    });

    test('noise of the right size is still not an answer', () async {
      final peer = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(peer.close);
      peer.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = peer.receive();
        if (datagram == null) return;
        final shaped = Uint8List(responseLength)..[0] = messageTypeResponse;
        shaped.setRange(8, 12, datagram.data.sublist(4, 8));
        peer.send(shaped, datagram.address, datagram.port);
      });

      expect(await _probeAgainst(peer.port), isA<ProbeSilence>());
    });

    test(
      'a name that does not resolve is a question with nowhere to go',
      () async {
        final result = await runHandshakeProbe(
          host: 'no-such-host.verqis.test',
          port: 51820,
          clientPrivateKey: _someKey,
          serverPublicKey: _otherKey,
          timeout: const Duration(milliseconds: 300),
          lookup: (host) => Future.error(SocketException('no such host')),
        );

        expect(result, isA<ProbeUnaskable>());
        expect((result as ProbeUnaskable).reason, 'name');
      },
    );

    for (final (where, probe) in [
      ('on its own isolate', _stoppedAside),
      ('on the calling one', _stoppedHere),
    ]) {
      test('a probe $where stopped once it has sent closes its socket long '
          'before the timeout', () async {
        final peer = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(peer.close);
        final heardFrom = Completer<int>();
        peer.listen((event) {
          if (event != RawSocketEvent.read) return;
          final datagram = peer.receive();
          if (datagram == null || heardFrom.isCompleted) return;
          heardFrom.complete(datagram.port);
        });

        final answer = probe(peer.port, until: heardFrom.future);
        final port = await heardFrom.future.timeout(_patience);
        final result = await answer.timeout(_patience);

        expect(result, isA<ProbeUnaskable>());
        expect((result as ProbeUnaskable).reason, 'cancelled');
        final successor = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          port,
          reuseAddress: false,
        );
        successor.close();
      });
    }

    test('a probe stopped before it opened its socket sends nothing', () async {
      final peer = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(peer.close);
      final first = Completer<Uint8List>();
      peer.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = peer.receive();
        if (datagram == null || first.isCompleted) return;
        first.complete(datagram.data);
      });

      final result = await _stoppedHere(
        peer.port,
        until: Future<void>.value(),
      ).timeout(_patience);

      expect(result, isA<ProbeUnaskable>());
      expect((result as ProbeUnaskable).reason, 'cancelled');
      // Datagrams on the loopback arrive in the order they were sent.
      peer.send(const [7], peer.address, peer.port);
      expect(await first.future.timeout(_patience), const [7]);
    });

    test('a key the config cannot use is answered before any packet', () async {
      final result = await runHandshakeProbe(
        host: '127.0.0.1',
        port: 51820,
        clientPrivateKey: 'nonsense',
        serverPublicKey: _otherKey,
        timeout: const Duration(milliseconds: 300),
      );

      expect(result, isA<ProbeUnaskable>());
      expect((result as ProbeUnaskable).reason, 'keys');
    });
  });
}

Future<ProbeResult> _probeAgainst(
  int port, {
  AwgObfuscation obfuscation = const AwgObfuscation(),
  Duration timeout = const Duration(milliseconds: 700),
}) async {
  final client = await generateWireGuardKeyPair();
  final server = await generateWireGuardKeyPair();
  return runHandshakeProbe(
    host: '127.0.0.1',
    port: port,
    clientPrivateKey: client.privateKey,
    serverPublicKey: server.publicKey,
    obfuscation: obfuscation,
    timeout: timeout,
  );
}

Future<ProbeResult> _stoppedAside(
  int port, {
  required Future<void> until,
}) async {
  final client = await generateWireGuardKeyPair();
  final server = await generateWireGuardKeyPair();
  return probeHandshake(
    host: '127.0.0.1',
    port: port,
    clientPrivateKey: client.privateKey,
    serverPublicKey: server.publicKey,
    timeout: _probeTimeout,
    until: until,
  );
}

Future<ProbeResult> _stoppedHere(
  int port, {
  required Future<void> until,
}) async {
  final client = await generateWireGuardKeyPair();
  final server = await generateWireGuardKeyPair();
  return runHandshakeProbe(
    host: '127.0.0.1',
    port: port,
    clientPrivateKey: client.privateKey,
    serverPublicKey: server.publicKey,
    timeout: _probeTimeout,
    until: until,
  );
}

const Duration _patience = Duration(seconds: 10);

/// Out of reach of [_patience], so only a stop ends the probe in time.
const Duration _probeTimeout = Duration(seconds: 60);

/// A generator that always answers zero, so a pick is the low end of its range.
final _fixed = _FixedRandom();

const String _someKey = 'YAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEA=';
const String _otherKey = 'YAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEE=';

class _FixedRandom implements Random {
  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;

  @override
  int nextInt(int max) => 0;
}
