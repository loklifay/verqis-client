import 'package:verqis_client/data/config/traffic_cover_codec.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:flutter_test/flutter_test.dart';

const TrafficCover _quiet = TrafficCover(mode: CoverMode.quiet);

ContainerConfig _container({
  TrafficCover cover = TrafficCover.off,
  Map<String, Object?> server = const {},
  Map<String, Object?> client = const {},
}) => ContainerConfig(
  containerName: 'amnezia-awg2',
  protocolConfig: OpaqueProtocolConfig(
    server: server,
    client: client,
    protocolName: 'awg',
  ),
  cover: cover,
);

void main() {
  group('the stored form of a profile', () {
    test('survives the round trip', () {
      const cover = TrafficCover(
        mode: CoverMode.quiet,
        minSize: 200,
        maxSize: 900,
        minPeriod: Duration(milliseconds: 300),
        maxPeriod: Duration(milliseconds: 1200),
        quietFor: Duration(seconds: 3),
      );

      expect(decodeTrafficCover(encodeTrafficCover(cover)), cover);
    });

    test('a profile that cannot be read is no profile', () {
      for (final settings in <Map<String, Object?>>[
        {},
        {'mode': 'Steady'},
        {'mode': 'steady', 'minSize': 4000, 'maxSize': 9000},
        {'mode': 'steady', 'minSize': 900, 'maxSize': 200},
        {'mode': 'quiet', 'quietFor': 900000},
      ]) {
        expect(
          decodeTrafficCover(settings),
          TrafficCover.off,
          reason: '$settings',
        );
      }
    });

    test('a steady profile keeps no silence of its own', () {
      final written = encodeTrafficCover(
        const TrafficCover(mode: CoverMode.steady),
      );

      expect(written.containsKey(TrafficCoverKeys.quietFor), isFalse);
    });
  });

  group('where to echo off', () {
    test('the gateway of the installed subnet comes before the resolver', () {
      final container = _container(
        cover: _quiet,
        server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
        client: {'client_ip': '10.8.1.6'},
      );

      expect(coverTargets(container, resolvers: ['1.1.1.1']), [
        '10.8.1.0',
        '1.1.1.1',
      ]);
    });

    test('a resolver nobody can parse is not a target', () {
      final container = _container(
        cover: _quiet,
        client: {'client_ip': '10.8.1.6/32'},
      );

      expect(coverTargets(container, resolvers: ['amnezia-dns', '1.1.1.1']), [
        '10.8.1.0',
        '1.1.1.1',
      ]);
    });

    test('the same address is never named twice', () {
      final container = _container(
        cover: _quiet,
        server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
        client: {'client_ip': '10.8.1.6/32'},
      );

      expect(coverTargets(container, resolvers: ['10.8.1.0']), ['10.8.1.0']);
    });
  });

  group('what a running tunnel is told', () {
    test('the profile and the targets together', () {
      final container = _container(
        cover: _quiet,
        client: {'client_ip': '10.8.1.6/32'},
      );

      final block = trafficCoverBlock(container, resolvers: ['1.1.1.1']);

      expect(block?[TrafficCoverKeys.mode], 'quiet');
      expect(
        block?[TrafficCoverKeys.minPeriod],
        _quiet.minPeriod.inMilliseconds,
      );
      expect(block?[TrafficCoverKeys.targets], ['10.8.1.0', '1.1.1.1']);
    });

    test('nothing at all for a container nobody turned cover on for', () {
      final container = _container(client: {'client_ip': '10.8.1.6/32'});

      expect(trafficCoverBlock(container, resolvers: ['1.1.1.1']), isNull);
    });

    test('nothing for a container with nowhere to echo off', () {
      final container = _container(cover: _quiet);

      expect(trafficCoverBlock(container, resolvers: const []), isNull);
    });
  });
}
