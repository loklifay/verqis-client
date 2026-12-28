import 'package:verqis_client/data/network/last_good_codec.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';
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

void main() {
  test('networks read back as themselves and in their order', () {
    final byNetwork = <NetworkFingerprint, ConnectionVariant>{
      _mobile: const ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-xray',
        endpoint: '8443',
      ),
      _home: const ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-awg2',
        cutHandshake: true,
      ),
    };

    final restored = decodeLastGoodByNetwork(
      encodeLastGoodByNetwork(byNetwork),
    );

    expect(restored, byNetwork);
    expect(restored.keys, [_mobile, _home]);
  });

  test('an entry that does not read is dropped, not the list', () {
    final stored = [
      'not json',
      '{"transport":"satellite","variant":"a|amnezia-awg2|"}',
      '{"transport":"wifi"}',
      ...encodeLastGoodByNetwork({
        _mobile: const ConnectionVariant(
          serverId: 'a',
          containerName: 'amnezia-xray',
        ),
      }),
    ];

    expect(decodeLastGoodByNetwork(stored).keys, [_mobile]);
  });

  test('nothing stored is no network', () {
    expect(decodeLastGoodByNetwork(null), isEmpty);
  });
}
