import 'dart:convert';

import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/protocol_codec.dart';
import 'package:verqis_client/data/config/xray_udp_masks.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:flutter_test/flutter_test.dart';

const Map<String, Object?> _hop = <String, Object?>{
  'type': 'udphop',
  'settings': <String, Object?>{
    'mode': 'intervalRemote',
    'remotePorts': '5000-6000',
  },
};

const Map<String, Object?> _salamander = <String, Object?>{
  'type': 'salamander',
  'settings': <String, Object?>{'password': 'cry'},
};

Map<String, Object?> _document(List<Object?> udp) => <String, Object?>{
  'outbounds': <Object?>[
    <String, Object?>{
      'protocol': 'hysteria',
      'streamSettings': <String, Object?>{
        'network': 'hysteria',
        'finalmask': <String, Object?>{'udp': udp},
      },
    },
    <String, Object?>{'protocol': 'freedom', 'tag': 'direct'},
  ],
};

List<Object?> _udpOf(Map<String, Object?> document) {
  final outbound = (document['outbounds']! as List).first as Map;
  final stream = outbound['streamSettings']! as Map;
  return (stream['finalmask']! as Map)['udp']! as List<Object?>;
}

void main() {
  group('withUdpHopMasks', () {
    test('moves the hop behind the masks it was stored ahead of', () {
      final fixed = withUdpHopMasks(_document(<Object?>[_hop, _salamander]));

      expect(_udpOf(fixed), <Object?>[_salamander, _hop]);
      expect((fixed['outbounds']! as List).last, <String, Object?>{
        'protocol': 'freedom',
        'tag': 'direct',
      });
    });

    test('a document already in order is the same object', () {
      final ordered = _document(<Object?>[_salamander, _hop]);
      final hopOnly = _document(<Object?>[_hop]);
      final noHop = _document(<Object?>[_salamander]);

      expect(withUdpHopMasks(ordered), same(ordered));
      expect(withUdpHopMasks(hopOnly), same(hopOnly));
      expect(withUdpHopMasks(noHop), same(noHop));
    });

    test('a stored text is rewritten only when it was out of order', () {
      final ordered = jsonEncode(_document(<Object?>[_salamander, _hop]));
      final reversed = jsonEncode(_document(<Object?>[_hop, _salamander]));

      expect(withUdpHopMasksIn(ordered), same(ordered));
      expect(withUdpHopMasksIn('{not json udphop'), '{not json udphop');
      expect(
        _udpOf(jsonDecode(withUdpHopMasksIn(reversed)) as Map<String, Object?>),
        <Object?>[_salamander, _hop],
      );
    });

    test('hopping of older cores becomes a mask', () {
      Map<String, Object?> written(Map<String, Object?> stream) =>
          <String, Object?>{
            'outbounds': <Object?>[
              <String, Object?>{
                'protocol': 'hysteria',
                'streamSettings': <String, Object?>{
                  'network': 'hysteria',
                  ...stream,
                },
              },
            ],
          };
      final inQuic = withUdpHopMasks(
        written({
          'finalmask': {
            'udp': [_salamander],
            'quicParams': {
              'udpHop': {'ports': '5000-6000', 'interval': '10-3'},
            },
          },
        }),
      );
      final inHysteria = withUdpHopMasks(
        written({
          'hysteriaSettings': {
            'auth': 'secret',
            'udphop': {'port': '5000-6000'},
          },
        }),
      );
      final stream =
          ((inHysteria['outbounds']! as List).single as Map)['streamSettings']!
              as Map;

      expect(_udpOf(inQuic), [
        _salamander,
        {
          'type': 'udphop',
          'settings': {
            'mode': 'intervalRemote',
            'remotePorts': '5000-6000',
            'interval': '10-10',
          },
        },
      ]);
      expect(_udpOf(inHysteria), [_hop]);
      expect(stream['hysteriaSettings'], {'auth': 'secret'});
    });

    test('a stored server comes back runnable without a new import', () {
      final config = decodeProtocolConfig('xray', <String, Object?>{
        ConfigKeys.lastConfig: jsonEncode(<String, Object?>{
          ConfigKeys.config: jsonEncode(
            _document(<Object?>[_hop, _salamander]),
          ),
        }),
      });
      final native = (config as XrayProtocolConfig).clientConfig!.nativeConfig;

      expect(_udpOf(jsonDecode(native) as Map<String, Object?>), <Object?>[
        _salamander,
        _hop,
      ]);
    });
  });
}
