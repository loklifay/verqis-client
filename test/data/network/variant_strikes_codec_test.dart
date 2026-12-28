import 'package:verqis_client/data/network/variant_strikes_codec.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/connection/variant_strikes.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:flutter_test/flutter_test.dart';

const NetworkFingerprint _home = NetworkFingerprint(
  transport: NetworkTransport.wifi,
  subnet: '192.168.1.0/24',
  gateway: '192.168.1.1',
);

const NetworkFingerprint _mobile = NetworkFingerprint(
  transport: NetworkTransport.cellular,
);

const ConnectionVariant _cut = ConnectionVariant(
  serverId: 'a',
  containerName: 'amnezia-awg2',
  endpoint: '8443',
  cutHandshake: true,
);

final DateTime _at = DateTime.fromMillisecondsSinceEpoch(1765540000000);

void main() {
  test('networks read back as themselves and in their order', () {
    final strikes = const VariantStrikes()
        .struck(_mobile, servers: ['b'], now: _at)
        .struck(_home, variants: [_cut], now: _at)
        .struck(_home, variants: [_cut], now: _at);

    final restored = decodeVariantStrikes(encodeVariantStrikes(strikes));

    expect(restored.byNetwork.keys, [_mobile, _home]);
    expect(restored.byNetwork[_home]?.variants, {_cut: Strike(2, _at)});
    expect(restored.byNetwork[_mobile]?.servers, {'b': Strike(1, _at)});
  });

  test('an entry that does not read is dropped, not the list', () {
    final stored = [
      'not json',
      '{"transport":"satellite","servers":{"b":{"count":1,"at":1}}}',
      '{"transport":"wifi","subnet":"192.168.1.0/24","gateway":"192.168.1.1",'
          '"variants":{"half":{"count":1,"at":1}},"servers":{"c":{"count":0,"at":1}}}',
      ...encodeVariantStrikes(
        const VariantStrikes().struck(_mobile, servers: ['b'], now: _at),
      ),
    ];

    expect(decodeVariantStrikes(stored).byNetwork.keys, [_mobile]);
  });

  test('nothing stored is no network', () {
    expect(decodeVariantStrikes(null).byNetwork, isEmpty);
  });
}
