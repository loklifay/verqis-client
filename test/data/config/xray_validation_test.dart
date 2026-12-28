import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/xray_validation.dart';
import 'package:verqis_client/data/tunnel/xray_rejection.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tunnel/fake_tunnel_channel.dart';
import 'config_fixtures.dart';

Map<String, Object?> _asked(Map<String, Object?> document) =>
    jsonDecode(xrayValidationDocument(jsonEncode(document))!)
        as Map<String, Object?>;

void main() {
  group('the document the core is asked about', () {
    test('leaves out the inbounds every session replaces', () {
      final asked = _asked(xrayDocument());

      expect(asked.containsKey('inbounds'), isFalse);
      expect(asked['outbounds'], xrayDocument()['outbounds']);
    });

    test('leaves out a rule that matched by a set alone', () {
      final asked = _asked({
        'outbounds': <Object?>[],
        'routing': {
          'domainStrategy': 'IPIfNonMatch',
          'rules': [
            {
              'ip': ['geoip:ru'],
              'outboundTag': 'direct',
            },
            {
              'domain': ['GeoSite:category-ads-all', 'full:kept.example'],
              'outboundTag': 'block',
            },
            {'port': '53', 'outboundTag': 'dns'},
          ],
        },
      });

      expect(asked['routing'], {
        'domainStrategy': 'IPIfNonMatch',
        'rules': [
          {
            'domain': ['full:kept.example'],
            'outboundTag': 'block',
          },
          {'port': '53', 'outboundTag': 'dns'},
        ],
      });
    });

    test('keeps a resolver whose domains were all sets', () {
      final asked = _asked({
        'outbounds': <Object?>[],
        'dns': {
          'hosts': {
            'geosite:category-ads-all': '127.0.0.1',
            'a.example': '::1',
          },
          'servers': [
            '1.1.1.1',
            {
              'address': '8.8.8.8',
              'domains': ['geosite:google'],
              'expectIPs': ['geoip:us'],
              'skipFallback': true,
            },
          ],
        },
      });

      expect(asked['dns'], {
        'hosts': {'a.example': '::1'},
        'servers': [
          '1.1.1.1',
          {'address': '8.8.8.8', 'skipFallback': true},
        ],
      });
    });

    test('is nothing for text that is not a document', () {
      expect(xrayValidationDocument('outbounds'), isNull);
      expect(xrayValidationDocument('[]'), isNull);
    });
  });

  group('the refusal of an import', () {
    late FakeTunnelChannel channel;

    setUp(() => channel = FakeTunnelChannel());
    tearDown(() => channel.dispose());

    test('names the section and the outbound the core refused', () async {
      channel.xrayRejection = const XrayRejection(
        section: 'outbounds',
        tag: 'proxy',
        message: 'failed to build outbound config',
      );

      expect(
        await xrayRefusal(
          channel,
          decodeServer(id: 'a', json: xrayImportedServerJson()),
        ),
        const ConfigFailure(
          ConfigFailureReason.xrayRejected,
          detail: 'outbounds (proxy)',
        ),
      );
      expect(channel.validatedDocuments, hasLength(1));
    });

    test('is nothing for a document the core builds', () async {
      expect(
        await xrayRefusal(
          channel,
          decodeServer(id: 'a', json: xrayImportedServerJson()),
        ),
        isNull,
      );
    });

    test('is nothing where the core could not be asked', () async {
      channel.validationFailure = const TunnelFailure(
        TunnelFailureReason.serviceUnavailable,
      );

      expect(
        await xrayRefusal(
          channel,
          decodeServer(id: 'a', json: xrayImportedServerJson()),
        ),
        isNull,
      );
    });

    test('asks nothing about a server without XRay', () async {
      final server = decodeServer(id: 'a', json: amneziaServerJson());

      expect(await xrayRefusal(channel, server), isNull);
      expect(channel.validatedDocuments, isEmpty);
      expect(carriesXrayDocument(server), isFalse);
    });
  });
}
