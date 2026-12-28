import 'dart:io';

import 'package:verqis_client/data/network/port_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('loopbackPortIsFree', () {
    test(
      'a port something listens on is not free, and is once it stops',
      () async {
        final listener = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final port = listener.port;

        expect(await loopbackPortIsFree(port), isFalse);

        await listener.close();
        expect(await loopbackPortIsFree(port), isTrue);
      },
    );
  });

  group('listensOnLoopback', () {
    test('hears a listener, and nothing once it stops', () async {
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = listener.port;

      expect(await listensOnLoopback('127.0.0.1', port), isTrue);

      await listener.close();
      expect(await listensOnLoopback('127.0.0.1', port), isFalse);
    });

    test('hears a listener on every interface', () async {
      final listener = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      addTearDown(listener.close);

      expect(await listensOnLoopback('127.0.0.1', listener.port), isTrue);
    });

    test('asks the address named, not another loopback one', () async {
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(listener.close);

      expect(await listensOnLoopback('127.0.0.2', listener.port), isFalse);
      expect(await listensOnLoopback('::1', listener.port), isFalse);
    });

    test(
      'hears a listener on IPv6 alone, by address and as localhost',
      () async {
        final listener = await ServerSocket.bind(
          InternetAddress.loopbackIPv6,
          0,
          v6Only: true,
        );
        addTearDown(listener.close);

        expect(await listensOnLoopback('::1', listener.port), isTrue);
        expect(await listensOnLoopback('localhost', listener.port), isTrue);
        expect(await listensOnLoopback('127.0.0.1', listener.port), isFalse);
      },
    );

    test('hears a listener on another loopback address', () async {
      final listener = await ServerSocket.bind('127.0.0.2', 0);
      addTearDown(listener.close);

      expect(await listensOnLoopback('127.0.0.2', listener.port), isTrue);
    });

    test('dials nothing past this machine', () async {
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(listener.close);

      expect(await listensOnLoopback('192.0.2.1', listener.port), isFalse);
      expect(await listensOnLoopback('proxy.test', listener.port), isFalse);
    });
  });
}
