import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/poll.dart';
import 'package:verqis_client/data/tunnel/knock.dart';
import 'package:verqis_client/domain/server/knock.dart';

ServerKnock _knock(List<KnockEntry> entries, {bool allowed = true}) =>
    ServerKnock(entries: entries, allowed: allowed);

KnockEntry _udp(
  int port, {
  String payload = '<b 0xdeadbeef>',
  String? expected,
  Duration timeout = const Duration(seconds: 5),
}) => KnockEntry(
  host: '127.0.0.1',
  port: port,
  transport: KnockTransport.udp,
  payload: payload,
  expectedResponse: expected,
  timeout: timeout,
);

Future<void> _until(String what, bool Function() ready) async {
  final arrived = await pollUntil(
    const Duration(seconds: 10),
    const Duration(milliseconds: 5),
    ready,
  );
  if (!arrived) fail('Never came: $what');
}

void main() {
  group('over UDP', () {
    late RawDatagramSocket peer;
    late List<Uint8List> received;

    setUp(() async {
      peer = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      received = <Uint8List>[];
    });

    tearDown(() => peer.close());

    void answerWith(List<int>? answer) {
      peer.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = peer.receive();
        if (datagram == null) return;
        received.add(datagram.data);
        if (answer != null) {
          peer.send(answer, datagram.address, datagram.port);
        }
      });
    }

    test('the payload arrives as the bytes the tags spell', () async {
      answerWith(null);

      final outcomes = await performKnock(
        _knock(<KnockEntry>[_udp(peer.port)]),
      );
      await _until('the payload', () => received.isNotEmpty);

      expect(outcomes, [KnockOutcome.sent]);
      expect(received.single, [0xde, 0xad, 0xbe, 0xef]);
    });

    test('the entries go in the order they were written', () async {
      answerWith(null);

      await performKnock(
        _knock(<KnockEntry>[
          _udp(peer.port, payload: '<b 0x01>'),
          _udp(peer.port, payload: '<b 0x02>'),
          _udp(peer.port, payload: '<b 0x03>'),
        ]),
      );
      await _until('the three payloads', () => received.length >= 3);

      expect(received.map((packet) => packet.single), [1, 2, 3]);
    });

    test('an expected answer is compared byte for byte', () async {
      answerWith(const [0xc0, 0xff, 0xee]);

      expect(
        await performKnock(
          _knock(<KnockEntry>[
            _udp(peer.port, expected: '<b 0xc0ffee>'),
            _udp(peer.port, expected: '<b 0xbadbad>'),
          ]),
        ),
        [KnockOutcome.matched, KnockOutcome.mismatch],
      );
    });

    test('an answer that never comes is a timeout, not a failure', () async {
      answerWith(null);

      expect(
        await performKnock(
          _knock(<KnockEntry>[
            _udp(
              peer.port,
              expected: '<b 0xc0ffee>',
              timeout: const Duration(milliseconds: 200),
            ),
          ]),
        ),
        [KnockOutcome.timeout],
      );
    });
  });

  group('over TCP', () {
    test('the payload is written and the answer read back', () async {
      final peer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(peer.close);
      final received = <int>[];
      peer.listen((socket) {
        socket.listen((chunk) {
          received.addAll(chunk);
          socket.add(const [0xc0, 0xff, 0xee]);
        });
      });

      final outcomes = await performKnock(
        _knock(<KnockEntry>[
          KnockEntry(
            host: '127.0.0.1',
            port: peer.port,
            transport: KnockTransport.tcp,
            payload: '<b 0xdeadbeef>',
            expectedResponse: '<b 0xc0ffee>',
            timeout: const Duration(seconds: 5),
          ),
        ]),
      );

      expect(outcomes, [KnockOutcome.matched]);
      expect(received, [0xde, 0xad, 0xbe, 0xef]);
    });

    test('a port nobody listens on fails rather than throws', () async {
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();

      expect(
        await performKnock(
          _knock(<KnockEntry>[
            KnockEntry(
              host: '127.0.0.1',
              port: port,
              transport: KnockTransport.tcp,
              payload: '<b 0xdeadbeef>',
              timeout: const Duration(milliseconds: 300),
            ),
          ]),
        ),
        [KnockOutcome.failed],
      );
    });
  });

  test('nothing is sent until the knock is allowed', () async {
    final peer = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(peer.close);
    var seen = 0;
    peer.listen((event) {
      if (event == RawSocketEvent.read && peer.receive() != null) seen++;
    });

    expect(
      await performKnock(_knock(<KnockEntry>[_udp(peer.port)], allowed: false)),
      isEmpty,
    );
    final canary = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(canary.close);
    canary.send(const [0], InternetAddress.loopbackIPv4, peer.port);
    await _until('the canary behind the knock', () => seen > 0);

    expect(seen, 1);
  });
}
