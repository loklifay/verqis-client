import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/github_releases.dart';

void main() {
  group('the release a «latest» redirect points at', () {
    test('is the tag of the repository that was asked', () {
      expect(
        releaseTagOf(
          Uri.parse('https://github.com/v2fly/geoip/releases/tag/202609050329'),
          'v2fly/geoip',
        ),
        '202609050329',
      );
    });

    test('a tag may carry the build number', () {
      expect(
        releaseTagOf(
          Uri.parse(
            'https://github.com/loklifay/verqis-client/releases/tag/'
            'v2026.9.27%2B1',
          ),
          'loklifay/verqis-client',
        ),
        'v2026.9.27+1',
      );
    });

    test('is nothing when the redirect leads elsewhere', () {
      for (final address in <String>[
        'https://github.com/someone/else/releases/tag/1',
        'https://example.com/v2fly/geoip/releases/tag/1',
        'http://github.com/v2fly/geoip/releases/tag/1',
        'https://github.com/v2fly/geoip/releases',
        'https://github.com/v2fly/geoip/releases/tag/../../etc',
      ]) {
        expect(
          releaseTagOf(Uri.parse(address), 'v2fly/geoip'),
          isNull,
          reason: address,
        );
      }
    });

    group('in the answer to the request for it', () {
      late HttpServer server;
      late HttpClient client;
      late Uri origin;
      late void Function(HttpResponse response) answer;
      final asked = <String>[];

      setUp(() async {
        asked.clear();
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        origin = Uri.http('127.0.0.1:${server.port}', '/');
        client = HttpClient();
        server.listen((request) {
          asked.add(request.uri.path);
          answer(request.response);
          request.response.close().ignore();
        });
      });
      tearDown(() async {
        client.close(force: true);
        await server.close(force: true);
      });

      Future<String?> tag() async {
        final request = await latestReleaseRequest(
          client,
          'v2fly/geoip',
          origin: origin,
        );
        final response = await request.close();
        await response.drain<void>();
        return latestReleaseTag(response, 'v2fly/geoip', origin: origin);
      }

      void redirect(HttpResponse response, String location) => response
        ..statusCode = HttpStatus.found
        ..headers.set(HttpHeaders.locationHeader, location);

      test('is read off a location relative to what was asked', () async {
        answer = (response) =>
            redirect(response, '/v2fly/geoip/releases/tag/202609050329');

        expect(await tag(), '202609050329');
        expect(asked, [
          '/v2fly/geoip/releases/latest',
        ], reason: 'the redirect is not followed');
      });

      test('is nothing where the answer leads elsewhere or nowhere', () async {
        for (final silent in <void Function(HttpResponse)>[
          (response) => redirect(
            response,
            'https://example.com/v2fly/geoip/releases/tag/1',
          ),
          (response) => response.statusCode = HttpStatus.notFound,
          (response) => response.headers.set(
            HttpHeaders.locationHeader,
            '/v2fly/geoip/releases/tag/1',
          ),
        ]) {
          answer = silent;

          expect(await tag(), isNull);
        }
      });
    });
  });
}
