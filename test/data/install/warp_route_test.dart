import 'package:verqis_client/data/install/warp_route.dart';
import 'package:verqis_client/domain/traffic/checked_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// The shape of a registration answer as wgcf reads it, with made-up keys.
const String _account = '''
{
  "id": "t.0000-device",
  "type": "a",
  "account": {"id": "0000-account", "account_type": "free"},
  "config": {
    "client_id": "YWJj",
    "peers": [
      {
        "public_key": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
        "endpoint": {
          "v4": "162.159.192.7:0",
          "v6": "[2606:4700:d0::a29f:c007]:0",
          "host": "engage.cloudflareclient.com:2408",
          "ports": [2408, 500, 1701, 4500]
        }
      }
    ],
    "interface": {
      "addresses": {"v4": "172.16.0.2", "v6": "2606:4700:110:8a36::1"}
    }
  },
  "token": "secret-token"
}
''';

const String _privateKey = 'cGFzc3dvcmQtbm90LWEta2V5LWJ1dC0zMi1ieXRlcyE=';

void main() {
  group('the registration answer', () {
    final route = warpRouteOfAccount(
      _account,
      '$_privateKey\n',
      services: const {CheckedService.chatGpt},
    );

    test('gives the peer, its IPv4 on the first port and both addresses', () {
      expect(
        route?.peerPublicKey,
        'bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=',
      );
      expect(route?.endpoint, '162.159.192.7:2408');
      expect(route?.addresses, ['172.16.0.2/32', '2606:4700:110:8a36::1/128']);
      expect(route?.secretKey, _privateKey);
    });

    test('takes the reserved bytes from the client id', () {
      expect(route?.reserved, [0x61, 0x62, 0x63]);
    });

    test('an answer without a port takes the one WARP listens on', () {
      final bare = warpRouteOfAccount(
        _account
            .replaceAll('"162.159.192.7:0"', '"162.159.192.7"')
            .replaceAll('"ports": [2408, 500, 1701, 4500]', '"ports": []'),
        _privateKey,
        services: const {CheckedService.chatGpt},
      );
      expect(bare?.endpoint, '162.159.192.7:2408');
    });

    test('an answer without a peer is no route', () {
      expect(
        warpRouteOfAccount(
          '{"config":{"client_id":"YWJj"}}',
          _privateKey,
          services: const {CheckedService.chatGpt},
        ),
        isNull,
      );
    });

    test('an error page is no route', () {
      expect(
        warpRouteOfAccount(
          '<html>429</html>',
          _privateKey,
          services: const {CheckedService.chatGpt},
        ),
        isNull,
      );
    });
  });

  group('the route file', () {
    final route = warpRouteOfAccount(
      _account,
      _privateKey,
      services: const {CheckedService.netflix, CheckedService.claude},
    )!;

    test('reads back as it was written', () {
      final read = WarpRoute.decode(route.encode());
      expect(read?.encode(), route.encode());
      expect(read?.services, {CheckedService.claude, CheckedService.netflix});
    });

    test('lists the domains of its services in their order', () {
      expect(route.domains, contains('domain:claude.ai'));
      expect(route.domains, contains('domain:nflxvideo.net'));
      expect(route.domains, isNot(contains('domain:openai.com')));
      expect(
        route.domains.indexOf('domain:claude.ai'),
        lessThan(route.domains.indexOf('domain:netflix.com')),
      );
    });

    test('without a service there is nothing to route', () {
      expect(WarpRoute.decode(route.withServices(const {}).encode()), isNull);
    });

    test('a file that is not a route is none', () {
      expect(WarpRoute.decode(''), isNull);
      expect(WarpRoute.decode('{"services":["claude"]}'), isNull);
    });
  });

  test('every checked service has domains to route', () {
    for (final service in CheckedService.values) {
      expect(warpServiceDomains[service], isNotEmpty, reason: service.name);
    }
  });
}
