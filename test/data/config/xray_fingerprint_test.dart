import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/xray_fingerprint.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _outbound(String security, {String? fingerprint}) =>
    <String, Object?>{
      'protocol': 'vless',
      'streamSettings': <String, Object?>{
        'security': security,
        '${security}Settings': <String, Object?>{
          'serverName': 'example.com',
          'fingerprint': ?fingerprint,
        },
      },
    };

String? _fingerprintOf(Map<String, Object?> document, String security) =>
    readString(
      readObject(
        readObject(
          readObjectList(document, 'outbounds').single,
          'streamSettings',
        ),
        '${security}Settings',
      ),
      'fingerprint',
    );

void main() {
  _staleGroup();

  group('withBrowserFingerprint', () {
    test('gives TLS and REALITY without a fingerprint the browser one', () {
      for (final security in ['tls', 'reality']) {
        final document = withBrowserFingerprint(<String, Object?>{
          'outbounds': <Object?>[_outbound(security)],
        });

        expect(_fingerprintOf(document, security), 'chrome', reason: security);
      }
    });

    test('keeps the fingerprint the config names', () {
      final document = withBrowserFingerprint(<String, Object?>{
        'outbounds': <Object?>[_outbound('reality', fingerprint: 'firefox')],
      });

      expect(_fingerprintOf(document, 'reality'), 'firefox');
    });

    test('leaves an outbound without TLS alone', () {
      final plain = <String, Object?>{'protocol': 'freedom'};

      final document = withBrowserFingerprint(<String, Object?>{
        'outbounds': <Object?>[plain],
      });

      expect(readObjectList(document, 'outbounds').single, plain);
    });
  });
  group('withXrayFingerprint', () {
    test('replaces the fingerprint of every TLS and REALITY outbound', () {
      final written = withXrayFingerprint(
        jsonEncode(<String, Object?>{
          'outbounds': <Object?>[
            _outbound('reality', fingerprint: 'chrome'),
            _outbound('tls'),
            <String, Object?>{'protocol': 'freedom'},
          ],
        }),
        'firefox',
      );
      final outbounds = readObjectList(
        jsonDecode(written) as Map<String, Object?>,
        'outbounds',
      );

      expect(
        _fingerprintOf(<String, Object?>{
          'outbounds': [outbounds[0]],
        }, 'reality'),
        'firefox',
      );
      expect(
        _fingerprintOf(<String, Object?>{
          'outbounds': [outbounds[1]],
        }, 'tls'),
        'firefox',
      );
      expect(outbounds[2], {'protocol': 'freedom'});
      expect(xrayFingerprintOf(written), 'firefox');
    });

    test('returns a document it cannot read as it came', () {
      expect(withXrayFingerprint('not json', 'firefox'), 'not json');
      expect(xrayFingerprintOf('not json'), isNull);
    });
  });

  group('xrayConfigWithFingerprint', () {
    XrayProtocolConfig config(Map<String, Object?> server) =>
        XrayProtocolConfig(
          server: server,
          client: const {},
          protocolName: 'xray',
          clientConfig: XrayClientConfig(
            nativeConfig: jsonEncode(<String, Object?>{
              'outbounds': <Object?>[
                _outbound('reality', fingerprint: 'chrome'),
              ],
            }),
            localPort: '10808',
            clientId: 'id',
          ),
        );

    test('an issued access keeps its setting beside the document', () {
      final chosen = xrayConfigWithFingerprint(
        config(const {'xray_fingerprint': 'chrome'}),
        'safari',
      )!;

      expect(chosen.server['xray_fingerprint'], 'safari');
      expect(xrayFingerprintOf(chosen.clientConfig!.nativeConfig), 'safari');
      expect(chosen.clientConfig!.localPort, '10808');
      expect(chosen.clientConfig!.clientId, 'id');
    });

    test('an imported config gets no setting it never had', () {
      final chosen = xrayConfigWithFingerprint(
        config(const {'isThirdPartyConfig': true}),
        'firefox',
      )!;

      expect(chosen.server, {'isThirdPartyConfig': true});
      expect(xrayFingerprintOf(chosen.clientConfig!.nativeConfig), 'firefox');
    });
  });
}

void _staleGroup() {
  String config(String security, String fingerprint) => jsonEncode({
    'outbounds': [_outbound(security, fingerprint: fingerprint)],
  });

  group('staleRealityFingerprintOf', () {
    test('names a fingerprint REALITY of the installed core refuses', () {
      expect(
        staleRealityFingerprintOf(config('reality', 'hellochrome_120')),
        'hellochrome_120',
      );
      for (final fingerprint in ['ios', 'android', 'qq', '360', 'random']) {
        expect(
          staleRealityFingerprintOf(config('reality', fingerprint)),
          fingerprint,
        );
      }
    });

    test('hands the server contract what the form offers and what import '
        'warns about', () {
      expect(
        staleRealityFingerprints.intersection(
          XrayDefaults.fingerprints.toSet(),
        ),
        isEmpty,
      );

      final written = const JsonEncoder.withIndent('  ').convert({
        'offered': XrayDefaults.fingerprints,
        'stale': staleRealityFingerprints.toList(),
      });
      final file = File('test/data/config/xray_fingerprints.json');
      if (Platform.environment['UPDATE_FIXTURES'] == '1') {
        file.writeAsStringSync('$written\n');
      }

      expect(
        file.readAsStringSync().trim(),
        written,
        reason:
            'rerun with UPDATE_FIXTURES=1 and then go test in '
            'tool/xray_server_contract',
      );
    });

    test('keeps quiet about a current one', () {
      for (final fingerprint in ['chrome', 'firefox', 'hellochrome_133']) {
        expect(
          staleRealityFingerprintOf(config('reality', fingerprint)),
          isNull,
          reason: fingerprint,
        );
      }
    });

    test('keeps quiet about TLS, whose server never reads the greeting', () {
      expect(
        staleRealityFingerprintOf(config('tls', 'hellochrome_120')),
        isNull,
      );
    });
  });
}
