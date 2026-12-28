import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/net/port_mapper_client.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_lease.dart';

/// The mapper's API on the loopback: answers [status] with [body] and keeps
/// what it was asked.
final class FakeMapper {
  late final HttpServer _server;

  int status = HttpStatus.ok;
  Object? body;
  final List<(String, Uri, String)> asked = [];

  HttpPortMapper get client => HttpPortMapper('127.0.0.1', port: _server.port);

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      asked.add((
        request.method,
        request.uri,
        await utf8.decoder.bind(request).join(),
      ));
      request.response.statusCode = status;
      if (body != null) request.response.write(jsonEncode(body));
      await request.response.close();
    });
  }

  Future<void> stop() => _server.close(force: true);
}

void main() {
  late FakeMapper mapper;

  setUp(() async {
    mapper = FakeMapper();
    await mapper.start();
  });

  tearDown(() => mapper.stop());

  group('asking what the device holds', () {
    test('reads the pool, the limit and its own ports', () async {
      mapper.body = {
        'allowed': true,
        'limit': 5,
        'used': 1,
        'pool': [
          {'from': 20000, 'to': 20999},
        ],
        'public': '203.0.113.7',
        'leases': [
          {
            'address': '10.8.1.5',
            'protocol': 'udp',
            'external': 20017,
            'internal': 20017,
            'name': 'Steam',
            'origin': 'natpmp',
            'created': '2026-12-07T10:00:00Z',
            'expires': '2026-12-07T11:00:00Z',
          },
        ],
      };

      final answer = await mapper.client.status();

      final status = (answer as PortMapperGranted<PortMapperStatus>).value;
      expect(status.allowed, isTrue);
      expect(status.limit, 5);
      expect(status.pool, [const PortRange(20000, 20999)]);
      expect(status.publicAddress, '203.0.113.7');
      final lease = status.leases.single;
      expect(lease.protocol, ForwardedProtocol.udp);
      expect(lease.external, 20017);
      expect(lease.origin, PortLeaseOrigin.natPmp);
      expect(lease.forSession, isTrue);
    });

    test('tcp and udp on one number count once', () {
      const status = PortMapperStatus(
        allowed: true,
        limit: 1,
        pool: [],
        leases: [
          PortLease(
            protocol: ForwardedProtocol.tcp,
            external: 20017,
            internal: 20017,
            origin: PortLeaseOrigin.app,
          ),
          PortLease(
            protocol: ForwardedProtocol.udp,
            external: 20017,
            internal: 20017,
            origin: PortLeaseOrigin.app,
          ),
        ],
      );

      expect(status.used, 1);
      expect(status.full, isTrue);
    });

    test('a device without the grant is told so, not left guessing', () async {
      mapper
        ..status = HttpStatus.forbidden
        ..body = {'error': 'forbidden'};

      final answer = await mapper.client.status();

      expect(
        (answer as PortMapperRefused<PortMapperStatus>).refusal,
        PortMapperRefusal.forbidden,
      );
    });

    test('a server with no mapper is silence', () async {
      final port = mapper._server.port;
      await mapper.stop();

      final answer = await HttpPortMapper('127.0.0.1', port: port).status();

      expect(
        (answer as PortMapperRefused<PortMapperStatus>).refusal,
        PortMapperRefusal.silent,
      );
    });
  });

  group('opening a port', () {
    test('asks for the number, the name and the lifetime', () async {
      mapper
        ..status = HttpStatus.created
        ..body = {'leases': <Object>[]};

      await mapper.client.open(
        protocol: ForwardedProtocol.both,
        port: 25565,
        name: 'Minecraft',
        lifetime: const Duration(minutes: 3),
      );

      final (method, uri, body) = mapper.asked.single;
      expect(method, 'POST');
      expect(uri.path, '/v1/ports');
      expect(jsonDecode(body), {
        'protocol': 'both',
        'port': 25565,
        'name': 'Minecraft',
        'lifetime': 180,
      });
    });

    test('any free port and for good are zeros', () async {
      mapper
        ..status = HttpStatus.created
        ..body = {'leases': <Object>[]};

      await mapper.client.open(protocol: ForwardedProtocol.tcp);

      expect(jsonDecode(mapper.asked.single.$3), containsPair('port', 0));
      expect(jsonDecode(mapper.asked.single.$3), containsPair('lifetime', 0));
    });

    test('each refusal keeps its reason', () async {
      for (final (code, error, refusal) in const [
        (429, 'limit', PortMapperRefusal.limit),
        (422, 'outside-pool', PortMapperRefusal.outsidePool),
        (409, 'taken', PortMapperRefusal.taken),
        (503, 'exhausted', PortMapperRefusal.exhausted),
      ]) {
        mapper
          ..status = code
          ..body = {'error': error};

        final answer = await mapper.client.open(
          protocol: ForwardedProtocol.tcp,
          port: 80,
        );

        expect((answer as PortMapperRefused<List<PortLease>>).refusal, refusal);
      }
    });
  });

  group('closing a port', () {
    test('names the transport and the number', () async {
      mapper.status = HttpStatus.noContent;

      final answer = await mapper.client.close(ForwardedProtocol.udp, 20017);

      expect(answer, isA<PortMapperGranted<void>>());
      final (method, uri, _) = mapper.asked.single;
      expect(method, 'DELETE');
      expect(uri.queryParameters, {'protocol': 'udp', 'port': '20017'});
    });
  });
}
