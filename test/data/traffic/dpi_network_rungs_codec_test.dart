import 'package:verqis_client/data/traffic/dpi_network_rungs_codec.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/traffic/dpi_auto_name.dart';
import 'package:verqis_client/domain/traffic/dpi_network_rungs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 6, 12);

  group('the stored rungs per network', () {
    test('the stored form reads back as it was', () {
      final rungs = const DpiNetworkRungs()
          .record(
            const NetworkFingerprint(transport: NetworkTransport.cellular),
            [DpiAutoName('a.example', rung: 2, strategy: 'fake', path: '6t')],
            now,
          )
          .record(
            const NetworkFingerprint(
              transport: NetworkTransport.wifi,
              subnet: '192.168.1.0/24',
              gateway: '192.168.1.1',
            ),
            const [DpiAutoName('b.example', rung: -1, path: '4t')],
            now,
          );

      final read = decodeDpiNetworkRungs([
        ...encodeDpiNetworkRungs(rungs),
        'not json',
        '{"transport": "carrier pigeon", "at": 1}',
      ]);

      expect(read, rungs);
      expect(read.networks.last.names.single.strategy, 'fake');
      expect(read.networks.last.names.single.climbedAt, now);
    });
  });
}
