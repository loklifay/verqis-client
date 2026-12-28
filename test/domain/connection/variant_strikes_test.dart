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

const ConnectionVariant _awg = ConnectionVariant(
  serverId: 'a',
  containerName: 'amnezia-awg2',
);

final DateTime _start = DateTime(2026, 12, 12, 12);

NetworkFingerprint _office(int index) => NetworkFingerprint(
  transport: NetworkTransport.ethernet,
  subnet: '10.0.$index.0/24',
  gateway: '10.0.$index.1',
);

void main() {
  group('VariantStrikes', () {
    test('a strike holds on its own network only', () {
      final strikes = const VariantStrikes().struck(
        _home,
        variants: [_awg],
        servers: ['b'],
        now: _start,
      );

      expect(strikes.variantsOn(_home, _start), {_awg});
      expect(strikes.serversOn(_home, _start), {'b'});
      expect(strikes.variantsOn(_mobile, _start), isEmpty);
      expect(strikes.variantsOn(null, _start), isEmpty);
    });

    test('a single strike is spent after one half-life', () {
      final strikes = const VariantStrikes().struck(
        _home,
        variants: [_awg],
        now: _start,
      );

      expect(strikes.variantsOn(_home, _start.add(strikeHalfLife * 0.9)), {
        _awg,
      });
      expect(strikes.variantsOn(_home, _start.add(strikeHalfLife)), isEmpty);
    });

    test('repeated strikes last longer, up to a ceiling', () {
      var strikes = const VariantStrikes();
      for (var time = 0; time < 10; time++) {
        strikes = strikes.struck(_home, variants: [_awg], now: _start);
      }

      expect(strikes.byNetwork[_home]?.variants[_awg]?.count, mostStrikes);
      expect(strikes.variantsOn(_home, _start.add(strikeHalfLife * 2.5)), {
        _awg,
      });
      expect(
        strikes.variantsOn(_home, _start.add(strikeHalfLife * 3)),
        isEmpty,
      );
    });

    test('nothing to strike changes nothing', () {
      const strikes = VariantStrikes();

      expect(identical(strikes.struck(_home, now: _start), strikes), isTrue);
    });

    test('the network struck longest ago is forgotten first', () {
      var strikes = const VariantStrikes();
      for (var index = 0; index <= VariantStrikes.networksKept; index++) {
        strikes = strikes.struck(_office(index), variants: [_awg], now: _start);
      }

      expect(strikes.byNetwork, hasLength(VariantStrikes.networksKept));
      expect(strikes.byNetwork.containsKey(_office(0)), isFalse);
      expect(strikes.byNetwork.keys.last, _office(VariantStrikes.networksKept));
    });
  });
}
