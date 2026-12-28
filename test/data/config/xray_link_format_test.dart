import 'dart:convert';

import 'package:verqis_client/data/config/xray_link_format.dart';
import 'package:verqis_client/data/config/xray_links.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:flutter_test/flutter_test.dart';

String _document(
  Map<String, Object?> outbound, {
  Map<String, Object?> extra = const {},
}) => jsonEncode(<String, Object?>{
  'log': <String, Object?>{'loglevel': 'error'},
  'inbounds': <Object?>[
    <String, Object?>{
      'listen': '127.0.0.1',
      'port': 10808,
      'protocol': 'socks',
      'settings': <String, Object?>{'udp': true},
    },
  ],
  'outbounds': <Object?>[outbound],
  ...extra,
});

Map<String, Object?> _vless(
  Map<String, Object?> stream, {
  String flow = '',
  String encryption = 'none',
}) => <String, Object?>{
  'protocol': 'vless',
  'settings': <String, Object?>{
    'address': 'vpn.example.org',
    'port': 443,
    'id': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
    'encryption': encryption,
    if (flow.isNotEmpty) 'flow': flow,
  },
  'streamSettings': stream,
};

/// The server settings of this app's own install, through the builder the
/// client document is made with.
Map<String, Object?> _ourStream(Map<String, Object?> settings) =>
    buildXrayStreamSettings(settings, side: XraySide.client);

XrayShareLink _formatted(String document, {String? name}) {
  final link = formatXrayLink(document, name: name);
  if (link == null) fail('no link for $document');
  return link;
}

Map<String, Object?> _readBack(XrayShareLink link) {
  final parsed = parseXrayLink(link.link);
  if (parsed == null) fail('the link did not parse back: ${link.link}');
  return (parsed.document['outbounds']! as List).first as Map<String, Object?>;
}

void main() {
  group('this app\'s own entrance', () {
    test('REALITY with vision and ML-DSA-65 loses nothing', () {
      final stream = _ourStream(const {})
        ..['realitySettings'] = xrayClientReality(
          const {},
          publicKey: 'HgFeDcBa987654321',
          shortId: 'a1b2c3d4e5f60718',
          mldsa65Verify: 'bWxkc2E2NS12ZXJpZnk',
        );
      final link = _formatted(
        _document(_vless(stream, flow: XrayDefaults.flow)),
        name: 'Берлин',
      );

      expect(link.link, startsWith('vless://'));
      expect(link.link, contains('pqv=bWxkc2E2NS12ZXJpZnk'));
      expect(link.lost, isEmpty);
      expect(parseXrayLink(link.link)?.name, 'Берлин');
    });

    test('XHTTP carries xmux and padding whole in extra', () {
      final stream = _ourStream(const {
        XraySettingKeys.transport: 'xhttp',
        XraySettingKeys.xmuxMaxConnectionsMax: '4',
      });
      final link = _formatted(_document(_vless(stream)));
      final extra = Uri.parse(link.link).queryParameters['extra'];

      expect(link.lost, isEmpty);
      expect(
        jsonDecode(extra!),
        containsPair('xmux', isA<Map<String, Object?>>()),
      );
      expect(jsonDecode(extra), containsPair('xPaddingObfsMode', true));
    });

    test('TLS keeps the pinned certificate as pcs', () {
      final stream = _ourStream(const {XraySettingKeys.security: 'tls'});
      (stream['tlsSettings']! as Map<String, Object?>)['pinnedPeerCertSha256'] =
          'q2s3zN2o2kC1wJ4yT0dYb3lJm7c8eA9fB0gH1iK2lM4=';
      final link = _formatted(_document(_vless(stream)));

      expect(link.lost, isEmpty);
      expect(Uri.parse(link.link).queryParameters['pcs'], isNotNull);
    });

    test('mKCP keeps mtu and tti and names the capacities it drops', () {
      final link = _formatted(
        _document(
          _vless(_ourStream(const {XraySettingKeys.transport: 'mkcp'})),
        ),
      );

      expect(Uri.parse(link.link).queryParameters['mtu'], '1350');
      expect(link.lost, [
        'streamSettings.kcpSettings.uplinkCapacity',
        'streamSettings.kcpSettings.downlinkCapacity',
        'streamSettings.kcpSettings.cwndMultiplier',
      ]);
    });
  });

  group('what a link cannot carry', () {
    test('is named by its place in the document', () {
      final outbound = _vless(<String, Object?>{
        'security': 'tls',
        'tlsSettings': <String, Object?>{'serverName': 'vpn.example.org'},
        'sockopt': <String, Object?>{'dialerProxy': 'fragment'},
      });
      final link = _formatted(
        _document(
          outbound,
          extra: <String, Object?>{
            'routing': <String, Object?>{'rules': <Object?>[]},
          },
        ),
      );

      expect(link.lost, ['routing', 'streamSettings.sockopt.dialerProxy']);
    });

    test('includes every other server of the document', () {
      final document =
          jsonDecode(_document(_vless(const {}))) as Map<String, Object?>;
      document['outbounds'] = <Object?>[
        _vless(const {}),
        <String, Object?>{'protocol': 'freedom', 'tag': 'direct'},
        _vless(const {}),
      ];

      expect(_formatted(jsonEncode(document)).lost, ['outbounds[2]']);
    });

    test('but not the final mask, which rides as fm', () {
      final mask = <String, Object?>{
        'tcp': <Object?>[
          <String, Object?>{
            'type': 'fragment',
            'settings': <String, Object?>{'packets': 'tlshello'},
          },
        ],
      };
      final link = _formatted(
        _document(
          _vless(<String, Object?>{'security': 'none', 'finalmask': mask}),
        ),
      );

      expect(link.lost, isEmpty);
      expect((_readBack(link)['streamSettings']! as Map)['finalmask'], mask);
    });
  });

  group('the other schemes', () {
    test('trojan over a websocket', () {
      final link = _formatted(
        _document(<String, Object?>{
          'protocol': 'trojan',
          'settings': <String, Object?>{
            'address': '2001:db8::1',
            'port': 8443,
            'password': 'p@ss:word',
          },
          'streamSettings': <String, Object?>{
            'network': 'ws',
            'wsSettings': <String, Object?>{
              'path': '/ws',
              'headers': <String, Object?>{'Host': 'cdn.example.org'},
            },
            'security': 'tls',
            'tlsSettings': <String, Object?>{
              'serverName': 'cdn.example.org',
              'fingerprint': 'firefox',
            },
          },
        }),
      );

      expect(
        link.link,
        startsWith('trojan://p%40ss%3Aword@[2001:db8::1]:8443'),
      );
      expect(link.lost, isEmpty);
    });

    test('vmess as the v2rayN blob, alpn and fingerprint included', () {
      final link = _formatted(
        _document(<String, Object?>{
          'protocol': 'vmess',
          'settings': <String, Object?>{
            'address': 'vpn.example.org',
            'port': 443,
            'id': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
            'alterId': 0,
            'security': 'aes-128-gcm',
          },
          'streamSettings': <String, Object?>{
            'network': 'grpc',
            'grpcSettings': <String, Object?>{
              'serviceName': 'tunnel',
              'multiMode': true,
            },
            'security': 'tls',
            'tlsSettings': <String, Object?>{
              'serverName': 'vpn.example.org',
              'alpn': <String>['h2'],
              'fingerprint': 'chrome',
            },
          },
        }),
        name: 'Paris',
      );

      expect(link.link, startsWith('vmess://'));
      expect(link.lost, isEmpty);
      expect(parseXrayLink(link.link)?.name, 'Paris');
    });

    for (final method in [
      'chacha20-ietf-poly1305',
      '2022-blake3-aes-128-gcm',
    ]) {
      test('shadowsocks with $method', () {
        final link = _formatted(
          _document(<String, Object?>{
            'protocol': 'shadowsocks',
            'settings': <String, Object?>{
              'address': '203.0.113.7',
              'port': 8388,
              'method': method,
              'password': 'c2VjcmV0K2tleS8=',
            },
          }),
        );

        expect(link.link, startsWith('ss://'));
        expect(link.lost, isEmpty);
      });
    }

    test('hysteria2 with hopping, salamander and a pinned certificate', () {
      final link = _formatted(
        _document(<String, Object?>{
          'protocol': 'hysteria',
          'settings': <String, Object?>{
            'version': 2,
            'address': 'vpn.example.org',
            'port': 443,
          },
          'streamSettings': <String, Object?>{
            'network': 'hysteria',
            'hysteriaSettings': <String, Object?>{'version': 2, 'auth': 'a:b'},
            'security': 'tls',
            'tlsSettings': <String, Object?>{
              'alpn': <String>['h3'],
              'serverName': 'vpn.example.org',
              'pinnedPeerCertSha256':
                  'q2s3zN2o2kC1wJ4yT0dYb3lJm7c8eA9fB0gH1iK2lM4=',
            },
            'finalmask': <String, Object?>{
              'udp': <Object?>[
                <String, Object?>{
                  'type': 'salamander',
                  'settings': <String, Object?>{'password': 'obfs'},
                },
                <String, Object?>{
                  'type': 'udphop',
                  'settings': <String, Object?>{
                    'mode': 'intervalRemote',
                    'remotePorts': '443,5000-6000',
                  },
                },
              ],
            },
          },
        }),
      );

      expect(
        link.link,
        startsWith('hysteria2://a%3Ab@vpn.example.org:443,5000-6000/'),
      );
      expect(link.lost, isEmpty);
    });

    test('hysteria2 with gecko and an interval', () {
      final link = _formatted(
        _document(<String, Object?>{
          'protocol': 'hysteria',
          'settings': <String, Object?>{
            'version': 2,
            'address': 'vpn.example.org',
            'port': 443,
          },
          'streamSettings': <String, Object?>{
            'network': 'hysteria',
            'hysteriaSettings': <String, Object?>{'version': 2, 'auth': 'a'},
            'security': 'tls',
            'tlsSettings': <String, Object?>{
              'alpn': <String>['h3'],
              'serverName': 'vpn.example.org',
            },
            'finalmask': <String, Object?>{
              'udp': <Object?>[
                <String, Object?>{
                  'type': 'salamander',
                  'settings': <String, Object?>{
                    'password': 'obfs',
                    'packetSize': '600-900',
                  },
                },
                <String, Object?>{
                  'type': 'udphop',
                  'settings': <String, Object?>{
                    'mode': 'intervalRemote',
                    'remotePorts': '5000-6000',
                    'interval': 10,
                  },
                },
              ],
            },
          },
        }),
      );

      expect(link.link, startsWith('hysteria2://a@vpn.example.org:443/'));
      expect(link.link, contains('obfs=gecko'));
      expect(link.link, isNot(contains('fm=')));
      expect(link.lost, isEmpty);
    });

    test('hysteria2 with a mask no parameter names takes fm', () {
      final mask = <String, Object?>{
        'udp': <Object?>[
          <String, Object?>{
            'type': 'noise',
            'settings': <String, Object?>{'reset': 60},
          },
        ],
        'quicParams': <String, Object?>{'congestion': 'bbr'},
      };
      final link = _formatted(
        _document(<String, Object?>{
          'protocol': 'hysteria',
          'settings': <String, Object?>{
            'version': 2,
            'address': 'vpn.example.org',
            'port': 443,
          },
          'streamSettings': <String, Object?>{
            'network': 'hysteria',
            'hysteriaSettings': <String, Object?>{'version': 2, 'auth': 'a'},
            'security': 'tls',
            'tlsSettings': <String, Object?>{
              'alpn': <String>['h3'],
            },
            'finalmask': mask,
          },
        }),
      );

      expect(link.lost, isEmpty);
      expect((_readBack(link)['streamSettings']! as Map)['finalmask'], mask);
    });

    test('a trojan server without TLS says so', () {
      final link = _formatted(
        _document(const <String, Object?>{
          'protocol': 'trojan',
          'settings': <String, Object?>{
            'address': 'vpn.example.org',
            'port': 80,
            'password': 'secret',
          },
        }),
      );

      expect(link.link, contains('security=none'));
      expect(link.lost, isEmpty);
    });

    test('an HTTP header over tcp, in both forms of a link', () {
      const stream = <String, Object?>{
        'tcpSettings': <String, Object?>{
          'header': <String, Object?>{
            'type': 'http',
            'request': <String, Object?>{
              'path': <String>['/a', '/b'],
              'headers': <String, Object?>{
                'Host': <String>['front.example.net'],
              },
            },
          },
        },
      };
      for (final protocol in ['vless', 'vmess']) {
        final link = _formatted(
          _document(<String, Object?>{
            'protocol': protocol,
            'settings': const <String, Object?>{
              'address': 'vpn.example.org',
              'port': 80,
              'id': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
            },
            'streamSettings': stream,
          }),
        );

        expect(link.lost, isEmpty, reason: protocol);
      }
    });

    test('MASQUE has no scheme of its own', () {
      expect(
        formatXrayLink(
          _document(<String, Object?>{
            'protocol': 'masque',
            'settings': <String, Object?>{
              'address': 'vpn.example.org',
              'port': 8443,
            },
          }),
        ),
        isNull,
      );
    });
  });
}
