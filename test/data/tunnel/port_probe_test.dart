import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/port_probe.dart';

/// Windows answers a refusal on the loopback only after retrying the SYN.
const Duration _timeout = Duration(seconds: 5);

/// Everything is answered by the loopback, so the test needs no network.
void main() {
  test('a port that accepts is an answer', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    expect(
      await probeSshPort(
        host: server.address.address,
        port: server.port,
        timeout: _timeout,
      ),
      isA<ProbeAnswered>(),
    );
  });

  test('a refusal is an answer too: the machine is there', () async {
    // Bound and closed again, so the number is free and certainly nobody's.
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();

    expect(
      await probeSshPort(
        host: InternetAddress.loopbackIPv4.address,
        port: port,
        timeout: _timeout,
      ),
      isA<ProbeAnswered>(),
    );
  });

  test('a probe stopped before it connects answers nothing', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    final result = await probeSshPort(
      host: server.address.address,
      port: server.port,
      timeout: _timeout,
      until: Future<void>.value(),
    );

    expect(result, isA<ProbeUnaskable>());
    expect((result as ProbeUnaskable).reason, 'cancelled');
  });

  test('a name that resolves nowhere is not a silent server', () async {
    final result = await probeSshPort(
      host: 'nowhere.test',
      port: 22,
      timeout: _timeout,
      lookup: (host) => Future.error(SocketException('no such host')),
    );

    expect(result, isA<ProbeUnaskable>());
    expect((result as ProbeUnaskable).reason, 'name');
  });
}
