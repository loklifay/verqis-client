import 'package:verqis_client/data/config/port_range_codec.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

const PortRange _band = PortRange(20000, 20100);

ContainerConfig _container(Map<String, Object?> settings) => ContainerConfig(
  containerName: 'amnezia-awg2',
  protocolConfig: const OpaqueProtocolConfig(
    server: {},
    client: {},
    protocolName: 'awg',
  ),
  patches: {ServerPatchId.portRange: settings},
);

void main() {
  group('the stored form of a band', () {
    test('survives the round trip', () {
      const range = ServerPortRange(
        ports: _band,
        selection: PortSelection.fixed,
        fixedPort: 20050,
      );

      final read = decodePortRange(encodePortRange(range));

      expect(read?.ports, _band);
      expect(read?.selection, PortSelection.fixed);
      expect(read?.chosenPort, 20050);
    });

    test('a drawn band keeps no port of its own', () {
      const range = ServerPortRange(ports: _band, fixedPort: 20050);

      expect(
        encodePortRange(range).containsKey(PortRangeKeys.fixedPort),
        isFalse,
      );
    });

    test('a mode nobody wrote is the one that draws', () {
      final read = decodePortRange(const {
        PortRangeKeys.from: 20000,
        PortRangeKeys.to: 20100,
      });

      expect(read?.selection, PortSelection.random);
    });

    test('numbers written as text are read as numbers', () {
      // Amnezia writes `port` as a number in one config and a string in another.
      final read = decodePortRange(const {
        PortRangeKeys.from: '20000',
        PortRangeKeys.to: '20100',
      });

      expect(read?.ports, _band);
    });
  });

  group('a band that cannot be read', () {
    test('is no band at all', () {
      expect(decodePortRange(const {}), isNull);
      expect(decodePortRange(const {PortRangeKeys.from: 20000}), isNull);
      expect(
        decodePortRange(const {
          PortRangeKeys.from: 20100,
          PortRangeKeys.to: 20000,
        }),
        isNull,
      );
      expect(
        decodePortRange(const {PortRangeKeys.from: 0, PortRangeKeys.to: 20000}),
        isNull,
      );
    });
  });

  group('the entrances a container offers', () {
    test('come from the band in its record', () {
      final container = _container(
        encodePortRange(
          const ServerPortRange(
            ports: _band,
            selection: PortSelection.fixed,
            fixedPort: 20050,
          ),
        ),
      );

      expect(portRangeEntrances(container), [20050]);
    });

    test('are none for a container with no band', () {
      expect(portRangeEntrances(_container(const {})), isEmpty);
    });
  });

  group('the stored form of a cadence', () {
    const hopping = PortHopping(
      enabled: true,
      minPeriod: Duration(seconds: 30),
      maxPeriod: Duration(seconds: 90),
      settleFor: Duration(seconds: 12),
    );

    test('survives the round trip beside the band', () {
      const range = ServerPortRange(ports: _band, hopping: hopping);

      expect(decodePortRange(encodePortRange(range))?.hopping, hopping);
    });

    test('is absent from a band that does not hop', () {
      final stored = encodePortRange(const ServerPortRange(ports: _band));

      expect(stored.containsKey(PortRangeKeys.hopping), isFalse);
      expect(stored.containsKey(PortRangeKeys.minPeriod), isFalse);
    });

    test('is off for a band that was stored before it existed', () {
      final read = decodePortRange(const {
        PortRangeKeys.from: 20000,
        PortRangeKeys.to: 20100,
      });

      expect(read?.hopping.enabled, isFalse);
      expect(read?.hopPlan, isNull);
    });

    test('is off wherever it cannot be read', () {
      final read = decodePortRange(const {
        PortRangeKeys.from: 20000,
        PortRangeKeys.to: 20100,
        PortRangeKeys.hopping: true,
        PortRangeKeys.minPeriod: 90,
        PortRangeKeys.maxPeriod: 30,
      });

      expect(read?.hopping.enabled, isFalse);
    });

    test('keeps the numbers it was given for a cadence it can read', () {
      final read = decodePortRange(const {
        PortRangeKeys.from: 20000,
        PortRangeKeys.to: 20100,
        PortRangeKeys.hopping: true,
        PortRangeKeys.minPeriod: 30,
        PortRangeKeys.maxPeriod: 90,
        PortRangeKeys.settleFor: 12,
      });

      expect(read?.hopping, hopping);
    });
  });

  group('what a container tells a live session', () {
    test('is the band and the cadence of its record', () {
      final container = _container(
        encodePortRange(
          const ServerPortRange(
            ports: _band,
            hopping: PortHopping(enabled: true),
          ),
        ),
      );

      expect(portHoppingPlan(container)?.ports, _band);
    });

    test('is nothing for a container with no band', () {
      expect(portHoppingPlan(_container(const {})), isNull);
    });

    test('is nothing for a band that does not hop', () {
      final container = _container(
        encodePortRange(const ServerPortRange(ports: _band)),
      );

      expect(portHoppingPlan(container), isNull);
    });
  });
}
