import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/xray_reality.dart';

/// Thirty-two bytes of unpadded base64url, the shape of a REALITY public key.
const String _publicKey = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8';

/// 1952 bytes, the size of an ML-DSA-65 public key.
final String _mldsa65Verify = base64Url
    .encode(List<int>.filled(1952, 7))
    .replaceAll('=', '');

Map<String, Object?> _document(Map<String, Object?> reality) =>
    <String, Object?>{
      'outbounds': <Map<String, Object?>>[
        <String, Object?>{
          'protocol': 'vless',
          'streamSettings': <String, Object?>{
            'network': 'tcp',
            'security': 'reality',
            'realitySettings': reality,
          },
        },
      ],
    };

void main() {
  group('a key the engine would raise', () {
    test('the shape a vless link turns into passes', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{
            'serverName': 'www.apple.com',
            'fingerprint': 'chrome',
            'publicKey': _publicKey,
            'shortId': '0123456789abcdef',
            'spiderX': '/',
          }),
        ),
        isNull,
      );
    });

    test('a short id and a spider path are both optional', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{'publicKey': _publicKey}),
        ),
        isNull,
      );
    });

    test('the newer spelling of the public key is read too', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{'password': _publicKey}),
        ),
        isNull,
      );
    });

    test('an ML-DSA-65 key of the full length passes', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{
            'publicKey': _publicKey,
            'mldsa65Verify': _mldsa65Verify,
          }),
        ),
        isNull,
      );
    });

    test('a fingerprint this build has not heard of is not refused', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{
            'publicKey': _publicKey,
            'fingerprint': 'chrome_133',
          }),
        ),
        isNull,
      );
    });

    test('a document without REALITY anywhere is not asked about', () {
      expect(
        invalidRealityParameter(<String, Object?>{
          'outbounds': <Map<String, Object?>>[
            <String, Object?>{
              'protocol': 'vless',
              'streamSettings': <String, Object?>{'security': 'tls'},
            },
          ],
        }),
        isNull,
      );
    });
  });

  group('a key the engine would refuse', () {
    test('a public key that lost a character', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{
            'publicKey': _publicKey.substring(0, 42),
          }),
        ),
        const XrayBadParameter('publicKey'),
      );
    });

    test('an ML-DSA-65 key cut short in transit', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{
            'publicKey': _publicKey,
            'mldsa65Verify': _mldsa65Verify.substring(0, 2000),
          }),
        ),
        const XrayBadParameter('mldsa65Verify'),
      );
    });

    test('a key with no public key at all', () {
      expect(
        invalidRealityParameter(
          _document(const <String, Object?>{'serverName': 'www.apple.com'}),
        ),
        const XrayBadParameter('publicKey'),
      );
    });

    test('a short id that is not hex', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{
            'publicKey': _publicKey,
            'shortId': 'zzzz',
          }),
        ),
        const XrayBadParameter('shortId'),
      );
    });

    test('a short id of an odd length', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{
            'publicKey': _publicKey,
            'shortId': 'abc',
          }),
        ),
        const XrayBadParameter('shortId'),
      );
    });

    test('a short id longer than the handshake carries', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{
            'publicKey': _publicKey,
            'shortId': '0123456789abcdef01',
          }),
        ),
        const XrayBadParameter('shortId'),
      );
    });

    test('a spider path that does not start at the root', () {
      expect(
        invalidRealityParameter(
          _document(<String, Object?>{
            'publicKey': _publicKey,
            'spiderX': 'search?q=1',
          }),
        ),
        const XrayBadParameter('spiderX'),
      );
    });

    test('the outbound that is broken need not be the first', () {
      final document = <String, Object?>{
        'outbounds': <Map<String, Object?>>[
          <String, Object?>{'protocol': 'freedom'},
          ..._document(<String, Object?>{
                'publicKey': 'not-a-key',
              })['outbounds']!
              as List<Map<String, Object?>>,
        ],
      };

      expect(
        invalidRealityParameter(document),
        const XrayBadParameter('publicKey'),
      );
    });

    test('an inbound is not judged by the rules of an outbound', () {
      expect(
        invalidRealityParameter(<String, Object?>{
          'inbounds': <Map<String, Object?>>[
            <String, Object?>{
              'protocol': 'vless',
              'streamSettings': <String, Object?>{
                'security': 'reality',
                'realitySettings': <String, Object?>{
                  'privateKey': _publicKey,
                  'shortIds': <String>['0123'],
                },
              },
            },
          ],
        }),
        isNull,
      );
    });
  });
}
