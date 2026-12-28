import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/traffic/dpi_auto_name.dart';
import 'package:verqis_client/domain/traffic/dpi_network_rungs.dart';
import 'package:flutter_test/flutter_test.dart';

NetworkFingerprint _wifi(int third) => NetworkFingerprint(
  transport: NetworkTransport.wifi,
  subnet: '192.168.$third.0/24',
  gateway: '192.168.$third.1',
);

List<String> _names(DpiNetworkRung entry) => [
  for (final name in entry.names) '${name.name} ${name.rung}',
];

void main() {
  final now = DateTime(2026, 11, 6, 12);

  group('the rungs per network', () {
    test(
      'a network learned on again moves first and keeps its other names',
      () {
        final rungs = const DpiNetworkRungs()
            .record(_wifi(1), const [DpiAutoName('a.example', rung: 1)], now)
            .record(_wifi(2), const [DpiAutoName('a.example', rung: 2)], now)
            .record(_wifi(1), const [
              DpiAutoName('b.example', rung: -1),
            ], now.add(const Duration(minutes: 1)));

        expect(
          [for (final entry in rungs.networks) entry.network],
          [_wifi(1), _wifi(2)],
        );
        expect(_names(rungs.networks.first), ['a.example 1', 'b.example -1']);
      },
    );

    test('a climb on one path of a name leaves its other paths', () {
      final rungs = const DpiNetworkRungs()
          .record(_wifi(1), const [
            DpiAutoName('a.example', rung: -1, path: '4t'),
            DpiAutoName('a.example', rung: 1, path: '6t'),
          ], now)
          .record(_wifi(1), const [
            DpiAutoName('a.example', rung: 2, path: '6t'),
          ], now.add(const Duration(minutes: 1)));

      expect(rungs.networks.single.names, const [
        DpiAutoName('a.example', rung: -1, path: '4t'),
        DpiAutoName('a.example', rung: 2, path: '6t'),
      ]);
    });

    test('past the bound the network learned on longest ago goes', () {
      var rungs = const DpiNetworkRungs();
      for (var network = 0; network <= dpiNetworkRungLimit; network++) {
        rungs = rungs.record(_wifi(network), const [
          DpiAutoName('a.example', rung: 1),
        ], now.add(Duration(minutes: network)));
      }

      expect(rungs.networks, hasLength(dpiNetworkRungLimit));
      expect(
        rungs.networks.map((entry) => entry.network),
        isNot(contains(_wifi(0))),
      );
    });

    test('a month old rung is no longer believed', () {
      final old = now.subtract(dpiNetworkRungLife);
      final rungs = const DpiNetworkRungs()
          .record(_wifi(1), [
            DpiAutoName('old.example', rung: 2, climbedAt: old),
          ], now)
          .record(_wifi(2), const [DpiAutoName('a.example', rung: 1)], old);

      final pruned = rungs.prunedAt(now);

      expect(pruned.networks, isEmpty);
      expect(
        const DpiNetworkRungs()
            .record(_wifi(1), const [DpiAutoName('a.example')], now)
            .prunedAt(now)
            .networks,
        hasLength(1),
      );
    });

    test('a name forgotten goes from every network, and an empty one too', () {
      final rungs = const DpiNetworkRungs()
          .record(_wifi(1), const [DpiAutoName('a.example', rung: 1)], now)
          .record(_wifi(2), const [
            DpiAutoName('a.example', rung: 2),
            DpiAutoName('b.example'),
          ], now)
          .without('a.example');

      expect(
        [for (final entry in rungs.networks) _names(entry)],
        [
          ['b.example 0'],
        ],
      );
    });

    test('a name forgotten and joined back stands on every network again', () {
      final held = const DpiNetworkRungs()
          .record(_wifi(1), const [DpiAutoName('a.example', rung: 1)], now)
          .record(_wifi(2), const [
            DpiAutoName('a.example', rung: 2),
            DpiAutoName('b.example'),
          ], now);

      final back = held.without('a.example').joined(held.only('a.example'));

      expect(
        [for (final entry in back.networks) _names(entry)],
        [
          ['b.example 0', 'a.example 2'],
          ['a.example 1'],
        ],
      );
    });
  });
}
