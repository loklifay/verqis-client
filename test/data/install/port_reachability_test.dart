import 'dart:io';

import 'package:verqis_client/data/install/port_reachability.dart';
import 'package:flutter_test/flutter_test.dart';

/// Everything is answered by the loopback, so the test needs no network.
void main() {
  group('knocking on a port', () {
    test('a socket that answers is open', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      expect(
        await probePort(server.address.address, server.port),
        PortReachability.open,
      );
    });

    test('a port nothing holds is a refusal, not silence', () async {
      // Bound and closed again, so the number is free and certainly nobody's.
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();

      expect(
        await probePort(InternetAddress.loopbackIPv4.address, port),
        PortReachability.refused,
      );
    });

    test('a name that resolves nowhere is unreachable', () async {
      Future<Socket> noSuchHost(String host, int port, {Duration? timeout}) =>
          Future.error(SocketException('Failed host lookup: $host'));

      expect(
        await probePort('nowhere.test', 80, connect: noSuchHost),
        PortReachability.unreachable,
      );
    });
  });

  group('doubting an open port', () {
    test(
      'a network that answers for everything is told apart from open',
      () async {
        // A SYN proxy answers the controls exactly as the port under test.
        final target = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final first = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final second = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        addTearDown(first.close);
        addTearDown(second.close);

        expect(
          await probePort(
            target.address.address,
            target.port,
            controlPorts: [first.port, second.port],
          ),
          PortReachability.answeredByNetwork,
        );
      },
    );

    test('one control answering is not enough to accuse the network', () async {
      final target = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final open = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closedPort = closed.port;
      await closed.close();
      addTearDown(target.close);
      addTearDown(open.close);

      expect(
        await probePort(
          target.address.address,
          target.port,
          controlPorts: [open.port, closedPort],
        ),
        PortReachability.open,
      );
    });

    test('a port that is not open is never doubted', () async {
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      final open = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(open.close);

      expect(
        await probePort(
          InternetAddress.loopbackIPv4.address,
          port,
          controlPorts: [open.port, open.port],
        ),
        PortReachability.refused,
      );
    });
  });
}
