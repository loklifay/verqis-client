import 'package:verqis_client/data/config/multihop_codec.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:flutter_test/flutter_test.dart';

const MultihopLink _link = MultihopLink(
  exitServerId: 'exit-server',
  exitContainer: 'amnezia-awg2',
  exitClientId: 'c2VydmVyLXB1YmxpYy1rZXktZm9yLXRoZS10ZXN0cw=',
  address: '10.9.0.7',
  config: '[Interface]\nTable = off\n',
  signatures: {'i1': '<b 0xf1e2d3>'},
  packetCost: 150,
  addresses: ['10.8.1.2', '10.8.1.5'],
  stay: ChainStay(
    countries: ['kz'],
    subnets: ['192.0.2.0/24'],
    packedRanges: 'cmFuZ2Vz',
  ),
);

void main() {
  group('the chain of an entry container', () {
    test('a round trip keeps every half of it', () {
      final read = decodeMultihop(encodeMultihop(_link));

      expect(read?.exitServerId, _link.exitServerId);
      expect(read?.exitContainer, _link.exitContainer);
      expect(read?.exitClientId, _link.exitClientId);
      expect(read?.address, _link.address);
      expect(read?.config, _link.config);
      expect(read?.signatures, _link.signatures);
      expect(read?.packetCost, _link.packetCost);
      expect(read?.addresses, _link.addresses);
      expect(read?.stay.countries, _link.stay.countries);
      expect(read?.stay.subnets, _link.stay.subnets);
      expect(read?.stay.packedRanges, _link.stay.packedRanges);
    });

    test('a container with no settings is the entry of nothing', () {
      expect(decodeMultihop(const {}), isNull);
    });

    test('a chain missing any of its halves is no chain', () {
      for (final key in const [
        MultihopKeys.exitServerId,
        MultihopKeys.exitContainer,
        MultihopKeys.exitClientId,
        MultihopKeys.address,
        MultihopKeys.config,
      ]) {
        final settings = Map<String, Object?>.of(encodeMultihop(_link))
          ..remove(key);

        expect(decodeMultihop(settings), isNull, reason: 'without $key');
      }
    });

    test('a set without signature packets asks for none to be written', () {
      final settings = encodeMultihop(
        const MultihopLink(
          exitServerId: 'exit-server',
          exitContainer: 'amnezia-awg2',
          exitClientId: 'key',
          address: '10.9.0.7',
          config: '[Interface]\n',
        ),
      );

      expect(settings.containsKey(MultihopKeys.signatures), isFalse);
      expect(decodeMultihop(settings)?.signatures, isEmpty);
    });

    test('changing who goes through it leaves the link itself alone', () {
      final changed = _link.going(const ['10.8.1.9'], stay: ChainStay.none);

      expect(changed.addresses, const ['10.8.1.9']);
      expect(changed.config, _link.config);
      expect(changed.exitClientId, _link.exitClientId);
    });

    test('the exit is the pair the XRay half keeps too', () {
      expect(
        _link.exit,
        const MultihopExit(serverId: 'exit-server', container: 'amnezia-awg2'),
      );
    });
  });
}
