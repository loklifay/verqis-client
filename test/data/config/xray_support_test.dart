import 'package:verqis_client/data/config/xray_registry.dart';
import 'package:verqis_client/data/config/xray_support.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _document({
  List<Map<String, Object?>>? inbounds,
  List<Map<String, Object?>>? outbounds,
  Map<String, Object?> extra = const <String, Object?>{},
}) => <String, Object?>{
  'inbounds':
      inbounds ??
      <Map<String, Object?>>[
        <String, Object?>{'protocol': 'socks', 'port': 10808},
      ],
  'outbounds':
      outbounds ??
      <Map<String, Object?>>[
        <String, Object?>{'protocol': 'vless'},
      ],
  ...extra,
};

Map<String, Object?> _outbound(
  String protocol, [
  Map<String, Object?>? stream,
]) {
  return <String, Object?>{'protocol': protocol, 'streamSettings': ?stream};
}

void main() {
  group('supported documents', () {
    test('the shape the wizard writes passes', () {
      expect(
        unsupportedXrayFeature(
          _document(
            outbounds: <Map<String, Object?>>[
              _outbound('vless', <String, Object?>{
                'network': 'tcp',
                'security': 'reality',
              }),
              _outbound('freedom'),
              _outbound('blackhole'),
            ],
            extra: const <String, Object?>{
              'log': <String, Object?>{'loglevel': 'warning'},
              'routing': <String, Object?>{'rules': <Object?>[]},
              'dns': <String, Object?>{'servers': <Object?>[]},
            },
          ),
        ),
        isNull,
      );
    });

    test('an absent network and security are the registered defaults', () {
      expect(
        unsupportedXrayFeature(
          _document(
            outbounds: <Map<String, Object?>>[
              _outbound('trojan', const <String, Object?>{'sockopt': {}}),
            ],
          ),
        ),
        isNull,
      );
    });

    test('every spelling of a transport is accepted', () {
      for (final String network in <String>[
        'raw',
        'tcp',
        'ws',
        'websocket',
        'kcp',
        'mkcp',
        'grpc',
        'httpupgrade',
        'xhttp',
        'splithttp',
      ]) {
        expect(
          unsupportedXrayFeature(
            _document(
              outbounds: <Map<String, Object?>>[
                _outbound('vmess', <String, Object?>{'network': network}),
              ],
            ),
          ),
          isNull,
          reason: '$network is registered and must import',
        );
      }
    });

    test('a Hysteria 2 outbound over its own transport passes', () {
      expect(
        unsupportedXrayFeature(
          _document(
            outbounds: <Map<String, Object?>>[
              _outbound('hysteria', <String, Object?>{
                'network': 'hysteria',
                'security': 'tls',
              }),
            ],
          ),
        ),
        isNull,
      );
    });

    test('a MASQUE outbound over its own transport passes', () {
      expect(
        unsupportedXrayFeature(
          _document(
            outbounds: <Map<String, Object?>>[
              _outbound('masque', <String, Object?>{
                'network': 'masque',
                'security': 'tls',
              }),
            ],
          ),
        ),
        isNull,
      );
    });

    test('XDRIVE over a remote storage passes', () {
      for (final String service in <String>['Google Drive', 'template']) {
        expect(
          unsupportedXrayFeature(
            _document(
              outbounds: <Map<String, Object?>>[
                _outbound('vless', <String, Object?>{
                  'network': 'xdrive',
                  'xdriveSettings': <String, Object?>{'service': service},
                }),
              ],
            ),
          ),
          isNull,
          reason: '$service is a storage the engine reaches over the network',
        );
      }
    });

    test(
      'an HTTP proxy beside the SOCKS inbound is not a reason to refuse',
      () {
        expect(
          unsupportedXrayFeature(
            _document(
              inbounds: <Map<String, Object?>>[
                <String, Object?>{'protocol': 'socks'},
                <String, Object?>{'protocol': 'http'},
              ],
            ),
          ),
          isNull,
        );
      },
    );
  });

  group('refusals', () {
    test('an outbound protocol the build does not carry', () {
      expect(
        unsupportedXrayFeature(
          _document(outbounds: <Map<String, Object?>>[_outbound('wireguard')]),
        ),
        const XrayUnsupported(feature: 'wireguard', removedUpstream: false),
      );
    });

    test('a section whose feature is not registered', () {
      expect(
        unsupportedXrayFeature(
          _document(
            extra: const <String, Object?>{
              'metrics': <String, Object?>{'tag': 'metrics'},
            },
          ),
        ),
        const XrayUnsupported(feature: 'metrics', removedUpstream: false),
      );
    });

    test('the reverse section, which the core itself dropped', () {
      expect(
        unsupportedXrayFeature(
          _document(
            extra: const <String, Object?>{
              'reverse': <String, Object?>{'bridges': <Object?>[]},
            },
          ),
        ),
        const XrayUnsupported(feature: 'reverse', removedUpstream: true),
      );
    });

    test('the observatory a balancer picks by is taken', () {
      expect(
        unsupportedXrayFeature(
          _document(
            extra: const <String, Object?>{
              'observatory': <String, Object?>{'subjectSelector': <Object?>[]},
              'burstObservatory': <String, Object?>{
                'subjectSelector': <Object?>[],
              },
            },
          ),
        ),
        isNull,
      );
    });

    test('a transport xray-core removed is told apart from one this build '
        'dropped', () {
      final XrayUnsupported? quic = unsupportedXrayFeature(
        _document(
          outbounds: <Map<String, Object?>>[
            _outbound('vmess', <String, Object?>{'network': 'quic'}),
          ],
        ),
      );
      expect(quic, isNotNull);
      expect(quic!.feature, 'quic');
      expect(quic.removedUpstream, isTrue);
    });

    test('an unused outbound is checked too', () {
      expect(
        unsupportedXrayFeature(
          _document(
            outbounds: <Map<String, Object?>>[
              _outbound('vless'),
              _outbound('freedom'),
              _outbound('wireguard'),
            ],
          ),
        ),
        const XrayUnsupported(feature: 'wireguard', removedUpstream: false),
      );
    });

    test('certificate checks switched off are named as gone from XRay', () {
      expect(
        unsupportedXrayFeature(
          _document(
            outbounds: <Map<String, Object?>>[
              _outbound('trojan', <String, Object?>{
                'security': 'tls',
                'tlsSettings': <String, Object?>{'allowInsecure': true},
              }),
            ],
          ),
        ),
        const XrayUnsupported(feature: 'allowInsecure', removedUpstream: true),
      );
    });

    test('the seed and header of mKCP are named as gone from XRay', () {
      for (final key in ['seed', 'header']) {
        expect(
          unsupportedXrayFeature(
            _document(
              outbounds: <Map<String, Object?>>[
                _outbound('vless', <String, Object?>{
                  'network': 'kcp',
                  'kcpSettings': <String, Object?>{key: 's3ed'},
                }),
              ],
            ),
          ),
          XrayUnsupported(feature: 'kcpSettings.$key', removedUpstream: true),
        );
      }
    });

    test('XDRIVE over a folder of this device', () {
      expect(
        unsupportedXrayFeature(
          _document(
            outbounds: <Map<String, Object?>>[
              _outbound('vless', <String, Object?>{
                'network': 'xdrive',
                'xdriveSettings': <String, Object?>{
                  'service': 'local',
                  'remoteFolder': '/tmp/xdrive',
                },
              }),
            ],
          ),
        ),
        const XrayUnsupported(feature: 'xdrive local', removedUpstream: false),
      );
    });

    test('a Lua script for routing or DNS', () {
      for (final String section in <String>['routing', 'dns']) {
        expect(
          unsupportedXrayFeature(
            _document(
              extra: <String, Object?>{
                section: <String, Object?>{'script': 'rules.lua'},
              },
            ),
          ),
          XrayUnsupported(feature: '$section.script', removedUpstream: false),
        );
      }
    });

    test('a Lua script for a mask, and not a mask without one', () {
      Map<String, Object?> masked(Map<String, Object?> settings) => _document(
        outbounds: <Map<String, Object?>>[
          _outbound('vless', <String, Object?>{
            'network': 'tcp',
            'finalmask': <String, Object?>{
              'udp': <Object?>[
                <String, Object?>{'type': 'noise', 'settings': settings},
              ],
            },
          }),
        ],
      );

      expect(
        unsupportedXrayFeature(masked(<String, Object?>{'script': 'n.lua'})),
        const XrayUnsupported(
          feature: 'finalmask script',
          removedUpstream: false,
        ),
      );
      expect(
        unsupportedXrayFeature(
          masked(<String, Object?>{
            'noise': <Object?>[
              <String, Object?>{'type': 'rand', 'packet': ''},
            ],
          }),
        ),
        isNull,
      );
    });

    test('a VLESS outbound that lets its server in, however it is nested', () {
      const reverse = {'tag': 'in'};
      for (final settings in <Map<String, Object?>>[
        {'address': 'vpn.example.org', 'port': 443, 'reverse': reverse},
        {
          'vnext': [
            {
              'address': 'vpn.example.org',
              'port': 443,
              'users': [
                {'id': 'uuid-1', 'reverse': reverse},
              ],
            },
          ],
        },
      ]) {
        expect(
          unsupportedXrayFeature({
            'outbounds': [
              {'protocol': 'vless', 'settings': settings},
            ],
          }),
          const XrayUnsupported(
            feature: 'vless reverse',
            removedUpstream: false,
          ),
        );
      }
    });

    test('a name is matched however it is cased', () {
      expect(
        unsupportedXrayFeature(
          _document(outbounds: <Map<String, Object?>>[_outbound('WireGuard')]),
        ),
        const XrayUnsupported(feature: 'wireguard', removedUpstream: false),
      );
    });
  });

  group('the registry itself', () {
    test('names nothing twice across the two directions', () {
      expect(xrayNetworks.intersection(xraySecurities), isEmpty);
    });

    test('everything xray-core removed is refused rather than registered', () {
      for (final String name in xrayRemovedUpstream.keys) {
        expect(xrayNetworks.contains(name), isFalse, reason: name);
      }
    });

    test('the sections it refuses are not empty of reasons', () {
      for (final MapEntry<String, String> entry
          in xrayUnsupportedSections.entries) {
        expect(entry.value, isNotEmpty, reason: entry.key);
      }
    });
  });
}
