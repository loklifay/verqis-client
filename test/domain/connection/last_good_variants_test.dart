import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/connection/last_good_variants.dart';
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

const ConnectionVariant _awg = ConnectionVariant(
  serverId: 'a',
  containerName: 'amnezia-awg2',
);

const ConnectionVariant _xray = ConnectionVariant(
  serverId: 'a',
  containerName: 'amnezia-xray',
);

NetworkFingerprint _office(int index) => NetworkFingerprint(
  transport: NetworkTransport.ethernet,
  subnet: '10.0.$index.0/24',
  gateway: '10.0.$index.1',
);

void main() {
  group('LastGoodVariants', () {
    test('each network keeps what worked on it', () {
      final remembered = const LastGoodVariants()
          .remembered(_awg, network: _home)
          .remembered(_xray, network: _mobile);

      expect(remembered.on(_home), _awg);
      expect(remembered.on(_mobile), _xray);
    });

    test('a network nothing worked on gets the last one overall', () {
      final remembered = const LastGoodVariants()
          .remembered(_awg, network: _home)
          .remembered(_xray, network: _mobile);

      expect(remembered.on(_office(1)), _xray);
      expect(remembered.on(null), _xray);
    });

    test('an unknown network moves only the overall one', () {
      final remembered = const LastGoodVariants()
          .remembered(_awg, network: _home)
          .remembered(_xray);

      expect(remembered.anywhere, _xray);
      expect(remembered.on(_home), _awg);
    });

    test('nothing new returns the same instance', () {
      final remembered = const LastGoodVariants()
          .remembered(_xray, network: _mobile)
          .remembered(_awg, network: _home);

      expect(remembered.remembered(_awg, network: _home), same(remembered));
      expect(remembered.remembered(_awg), same(remembered));
    });

    test('the same answer again is still news for an older network', () {
      final remembered = const LastGoodVariants()
          .remembered(_awg, network: _home)
          .remembered(_awg, network: _mobile);

      final again = remembered.remembered(_awg, network: _home);

      expect(again, isNot(same(remembered)));
      expect(again.byNetwork.keys.last, _home);
    });

    test('the network remembered longest ago falls off', () {
      var remembered = const LastGoodVariants().remembered(
        _awg,
        network: _home,
      );
      for (var index = 0; index < LastGoodVariants.networksKept; index++) {
        remembered = remembered.remembered(_xray, network: _office(index));
      }

      expect(remembered.byNetwork, hasLength(LastGoodVariants.networksKept));
      expect(remembered.byNetwork.containsKey(_home), isFalse);
      expect(remembered.byNetwork.keys.last, _office(15));
    });
  });
}
