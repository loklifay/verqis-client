import 'dart:convert';

import 'package:verqis_client/data/config/geo_codes.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'config_fixtures.dart';

/// An XRay server whose document carries the routing rules given here.
Server serverRouting(List<Map<String, Object?>> rules) {
  final json = xrayServerJson();
  final container = (json['containers']! as List).first as Map<String, Object?>;
  final xray = container['xray']! as Map<String, Object?>;
  xray['last_config'] = jsonEncode({
    'hostName': '203.0.113.20',
    'port': 443,
    'config': jsonEncode({
      'routing': {'rules': rules},
    }),
  });
  return decodeServer(id: 'a', json: json);
}

void main() {
  test('the sets a foreign document asks for are read out of its rules', () {
    final server = serverRouting([
      {
        'type': 'field',
        'domain': ['geosite:category-ads-all', 'full:kept.example'],
        'outboundTag': 'block',
      },
      {
        'type': 'field',
        'ip': ['geoip:ru', 'geoip:private', '203.0.113.0/24'],
        'outboundTag': 'direct',
      },
    ]);

    final asked = geoCodesInRouting(server);

    expect(asked.countries, {'ru', 'private'});
    expect(asked.categories, {'category-ads-all'});
  });

  test('a negated set still needs the table it negates', () {
    final server = serverRouting([
      {
        'type': 'field',
        'ip': ['geoip:!ru'],
      },
    ]);

    expect(geoCodesInRouting(server).countries, {'ru'});
  });

  test('a document with no routing asks for nothing', () {
    final server = decodeServer(id: 'a', json: xrayServerJson());

    final asked = geoCodesInRouting(server);

    expect(asked.countries, isEmpty);
    expect(asked.categories, isEmpty);
  });

  test('a server of another protocol asks for nothing', () {
    final server = decodeServer(id: 'a', json: amneziaServerJson());

    expect(geoCodesInRouting(server).countries, isEmpty);
  });

  test('the sets under dns are read as well as those under routing', () {
    final json = xrayServerJson();
    final container =
        (json['containers']! as List).first as Map<String, Object?>;
    (container['xray']! as Map<String, Object?>)['last_config'] = jsonEncode({
      'hostName': '203.0.113.20',
      'port': 443,
      'config': jsonEncode({
        'dns': {
          'servers': [
            {
              'address': '1.1.1.1',
              'domains': ['geosite:cn'],
              'expectIPs': ['geoip:cn'],
            },
          ],
        },
      }),
    });

    final asked = geoCodesInRouting(decodeServer(id: 'a', json: json));

    expect(asked.categories, {'cn'});
    expect(asked.countries, {'cn'});
  });

  group('whether a built session needs the tables', () {
    test('a country among the name rules needs them', () {
      expect(
        tunnelConfigNamesGeoSets(<String, Object?>{
          'domainRules': [
            {'kind': 'zone', 'value': 'ru', 'direction': 'bypass'},
            {'kind': 'geoip', 'value': 'ru', 'direction': 'bypass'},
          ],
        }),
        isTrue,
      );
    });

    test('a set with a table of its own does not, one beside it does', () {
      final own = {
        'kind': 'geosite',
        'value': 'ads',
        'direction': 'block',
        'table': 'a' * 64,
      };
      final shared = {'kind': 'geosite', 'value': 'ads', 'direction': 'block'};

      expect(
        tunnelConfigNamesGeoSets(<String, Object?>{
          'domainRules': [own],
        }),
        isFalse,
      );
      expect(
        geoCodesInTunnelConfig(<String, Object?>{
          'domainRules': [own, shared],
        }).categories,
        {'ads'},
      );
    });

    test('a set inside the XRay document needs them', () {
      expect(
        tunnelConfigNamesGeoSets(<String, Object?>{
          'xray_config_data': <String, Object?>{
            'config': jsonEncode({
              'routing': {
                'rules': [
                  {
                    'type': 'field',
                    'domain': ['geosite:category-ads-all'],
                  },
                ],
              },
            }),
          },
        }),
        isTrue,
      );
    });

    test('a session with neither needs nothing', () {
      expect(
        tunnelConfigNamesGeoSets(<String, Object?>{
          'domainRules': [
            {'kind': 'domain', 'value': 'example.com', 'direction': 'tunnel'},
          ],
          'xray_config_data': <String, Object?>{
            'config': jsonEncode({
              'routing': {
                'rules': [
                  {
                    'type': 'field',
                    'ip': ['203.0.113.0/24'],
                  },
                ],
              },
            }),
          },
        }),
        isFalse,
      );
    });
  });
}
