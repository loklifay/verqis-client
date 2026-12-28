import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/net/https_fetch.dart';

import '../backup/throwaway_certificates.dart';

/// A proxy port that writes down the head of every request and refuses it, as
/// a session whose server is down would.
final class FakeProxyPort {
  late final ServerSocket _socket;
  final List<String> heads = <String>[];

  int get port => _socket.port;

  Future<void> start() async {
    _socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _socket.listen((client) {
      final received = StringBuffer();
      client.listen((bytes) {
        received.write(latin1.decode(bytes));
        final text = received.toString();
        if (!text.contains('\r\n\r\n')) return;
        heads.add(text.substring(0, text.indexOf('\r\n\r\n')));
        client
          ..write('HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n')
          ..close();
      });
    });
  }

  Future<void> stop() => _socket.close();
}

/// A loopback server that answers each path from [routes] and writes down
/// every request it was asked, headers included.
final class FakeWebServer {
  FakeWebServer(this.routes);

  final Map<String, void Function(HttpResponse response)> routes;
  final List<HttpRequest> asked = <HttpRequest>[];
  late final HttpServer _server;

  int get port => _server.port;

  Future<void> start({bool secure = true}) async {
    _server = secure
        ? await HttpServer.bindSecure(
            InternetAddress.loopbackIPv4,
            0,
            SecurityContext()
              ..useCertificateChainBytes(utf8.encode(firstCertificate))
              ..usePrivateKeyBytes(utf8.encode(firstKey)),
          )
        : await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      asked.add(request);
      final response = request.response;
      final answer = routes[request.uri.path];
      if (answer == null) {
        response.statusCode = HttpStatus.notFound;
      } else {
        answer(response);
      }
      await response.close();
    });
  }

  Future<void> stop() => _server.close(force: true);
}

/// Every `HttpClient` made inside trusts the throwaway certificate, which names
/// 127.0.0.1 alone, for `localhost` too, a second host on the same machine.
final class _TrustThrowaway extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(
        SecurityContext()
          ..setTrustedCertificatesBytes(utf8.encode(firstCertificate)),
      )..badCertificateCallback = (_, host, _) => host == 'localhost';
}

void Function(HttpResponse) _redirectTo(String location) =>
    (response) => response
      ..statusCode = HttpStatus.found
      ..headers.set(HttpHeaders.locationHeader, location);

/// A loopback port nothing listens on, so a direct attempt is refused at once.
Future<int> _closedPort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

void main() {
  late FakeProxyPort proxy;
  late Uri unreachable;

  setUp(() async {
    proxy = FakeProxyPort();
    await proxy.start();
    unreachable = Uri.parse('https://127.0.0.1:${await _closedPort()}/sub/x');
  });

  tearDown(() => proxy.stop());

  group('fetchHttps', () {
    test('tries the proxy session once a direct fetch reaches nothing', () async {
      final answer = await fetchHttps(
        unreachable,
        what: 'A test',
        maxBytes: 1024,
        limit: const Duration(seconds: 5),
        via: (port: proxy.port, user: 'reader', password: 'p@ss'),
      );

      expect(answer.failure, HttpsFetchFailure.unreachable);
      expect(proxy.heads, hasLength(1));
      expect(
        proxy.heads.single,
        startsWith('CONNECT 127.0.0.1:${unreachable.port}'),
      );
      expect(
        proxy.heads.single.toLowerCase(),
        contains(
          'proxy-authorization: basic ${base64.encode(utf8.encode('reader:p@ss'))}'
              .toLowerCase(),
        ),
      );
    });

    test('stays direct with credentials dart:io cannot spell', () async {
      final answer = await fetchHttps(
        unreachable,
        what: 'A test',
        maxBytes: 1024,
        limit: const Duration(seconds: 5),
        via: (port: proxy.port, user: 'a:b', password: 'secret'),
      );

      expect(answer.failure, HttpsFetchFailure.unreachable);
      expect(proxy.heads, isEmpty);
    });
  });

  group('fetchHttps redirects', () {
    final trusted = _TrustThrowaway();

    test('follows one to another https address', () async {
      final target = FakeWebServer({
        '/sub': (response) => response.write('vless://example'),
      });
      await target.start();
      final origin = FakeWebServer({
        '/x': _redirectTo('https://127.0.0.1:${target.port}/sub'),
      });
      await origin.start();
      addTearDown(target.stop);
      addTearDown(origin.stop);

      final answer = await HttpOverrides.runWithHttpOverrides(
        () => fetchHttps(
          Uri.parse('https://127.0.0.1:${origin.port}/x'),
          what: 'A test',
          maxBytes: 1024,
          headers: const {'x-hwid': 'device'},
        ),
        trusted,
      );

      expect(answer.body, 'vless://example');
      expect(target.asked.single.headers.value('x-hwid'), 'device');
    });

    test('keeps the host headers at the host of the address', () async {
      final target = FakeWebServer({
        '/rules': (response) => response.write('{}'),
      });
      await target.start();
      final origin = FakeWebServer({
        '/x': _redirectTo('/y'),
        '/y': _redirectTo('https://localhost:${target.port}/rules'),
      });
      await origin.start();
      addTearDown(target.stop);
      addTearDown(origin.stop);

      final answer = await HttpOverrides.runWithHttpOverrides(
        () => fetchHttps(
          Uri.parse('https://127.0.0.1:${origin.port}/x'),
          what: 'A test',
          maxBytes: 1024,
          headers: const {'x-agent': 'agent'},
          hostHeaders: const {'x-hwid': 'device'},
        ),
        trusted,
      );

      expect(answer.body, '{}');
      expect(
        [for (final asked in origin.asked) asked.headers.value('x-hwid')],
        ['device', 'device'],
      );
      expect(target.asked.single.headers.value('x-agent'), 'agent');
      expect(target.asked.single.headers.value('x-hwid'), isNull);
    });

    test('never asks an http hop', () async {
      final plain = FakeWebServer({
        '/sub': (response) => response.write('vless://example'),
      });
      await plain.start(secure: false);
      final origin = FakeWebServer({
        '/x': _redirectTo('http://127.0.0.1:${plain.port}/sub'),
      });
      await origin.start();
      addTearDown(plain.stop);
      addTearDown(origin.stop);

      final answer = await HttpOverrides.runWithHttpOverrides(
        () => fetchHttps(
          Uri.parse('https://127.0.0.1:${origin.port}/x'),
          what: 'A test',
          maxBytes: 1024,
          headers: const {'x-hwid': 'device'},
        ),
        trusted,
      );

      expect(answer.failure, HttpsFetchFailure.refused);
      expect(plain.asked, isEmpty);
    });

    test('gives up past five', () async {
      final loop = FakeWebServer({'/x': _redirectTo('/x')});
      await loop.start();
      addTearDown(loop.stop);

      final answer = await HttpOverrides.runWithHttpOverrides(
        () => fetchHttps(
          Uri.parse('https://127.0.0.1:${loop.port}/x'),
          what: 'A test',
          maxBytes: 1024,
        ),
        trusted,
      );

      expect(answer.failure, HttpsFetchFailure.refused);
      expect(loop.asked, hasLength(6));
    });
  });

  group('fetchHttps failures', () {
    final trusted = _TrustThrowaway();

    test('reads a 429 as unavailable and keeps its retry-after', () async {
      final busy = FakeWebServer({
        '/x': (response) => response
          ..statusCode = HttpStatus.tooManyRequests
          ..headers.set('retry-after', '120'),
      });
      await busy.start();
      addTearDown(busy.stop);

      final answer = await HttpOverrides.runWithHttpOverrides(
        () => fetchHttps(
          Uri.parse('https://127.0.0.1:${busy.port}/x'),
          what: 'A test',
          maxBytes: 1024,
        ),
        trusted,
      );

      expect(answer.failure, HttpsFetchFailure.unavailable);
      expect(answer.headers['retry-after'], '120');
    });
  });

  group('retryAfterOf', () {
    final now = DateTime.utc(2026, 12, 12, 10);

    test('adds seconds to now', () {
      expect(
        retryAfterOf({'retry-after': '90'}, now),
        now.add(const Duration(seconds: 90)),
      );
    });

    test('reads an HTTP date', () {
      expect(
        retryAfterOf({'retry-after': 'Sat, 12 Dec 2026 11:30:00 GMT'}, now),
        DateTime.utc(2026, 12, 12, 11, 30),
      );
    });

    test('ignores what it cannot read', () {
      expect(retryAfterOf({'retry-after': 'soon'}, now), isNull);
      expect(retryAfterOf({'retry-after': '-5'}, now), isNull);
      expect(retryAfterOf(const {}, now), isNull);
    });
  });
}
