import 'dart:math';

import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:flutter_test/flutter_test.dart';

const PortRange _band = PortRange(20000, 20100);

void main() {
  group('which port a session goes to', () {
    test('a drawn entrance is two ports of the band, and they differ', () {
      const range = ServerPortRange(ports: _band);

      for (var seed = 0; seed < 50; seed++) {
        final entrances = range.entrances(Random(seed));

        expect(entrances, hasLength(2));
        expect(entrances.toSet(), hasLength(2));
        for (final port in entrances) {
          expect(_band.contains(port), isTrue, reason: '$port');
        }
      }
    });

    test('a fixed entrance is one port, and it is the stored one', () {
      const range = ServerPortRange(
        ports: _band,
        selection: PortSelection.fixed,
        fixedPort: 20050,
      );

      expect(range.entrances(Random(1)), [20050]);
      expect(range.entrances(Random(2)), [20050]);
    });

    test('a band of one port is one entrance', () {
      const range = ServerPortRange(ports: PortRange(20000, 20000));

      expect(range.entrances(Random(1)), [20000]);
    });

    test('a stored port the band no longer covers is not an entrance', () {
      const range = ServerPortRange(
        ports: _band,
        selection: PortSelection.fixed,
        fixedPort: 40000,
      );

      expect(range.chosenPort, _band.from);
    });

    test('a fixed range with no port of its own starts where it starts', () {
      const range = ServerPortRange(
        ports: _band,
        selection: PortSelection.fixed,
      );

      expect(range.entrances(Random(1)), [_band.from]);
    });
  });

  group('the band offered when there is nothing to show', () {
    test('is a hundred ports in the upper half', () {
      for (var seed = 0; seed < 50; seed++) {
        final range = suggestedPortRange(Random(seed));

        expect(range.ports.length, defaultPortRangeLength);
        expect(range.ports.from, greaterThanOrEqualTo(32768));
        expect(range.ports.to, lessThanOrEqualTo(maximumPort));
      }
    });

    test('does not start at the same place twice', () {
      final starts = <int>{
        for (var seed = 0; seed < 20; seed++)
          suggestedPortRange(Random(seed)).ports.from,
      };

      expect(starts.length, greaterThan(1));
    });

    test('is drawn each time', () {
      expect(suggestedPortRange().selection, PortSelection.random);
    });

    test('does not hop until somebody asks it to', () {
      expect(suggestedPortRange().hopping.enabled, isFalse);
      expect(suggestedPortRange().hopPlan, isNull);
    });
  });

  group('what a live session is told to do with its entrance', () {
    const hopping = PortHopping(enabled: true);

    test('is the band it entered by, and the cadence beside it', () {
      const range = ServerPortRange(ports: _band, hopping: hopping);

      final plan = range.hopPlan;
      expect(plan, isNotNull);
      expect(plan!.ports, _band);
      expect(plan.minPeriod, PortHopping.defaultMinPeriod);
      expect(plan.maxPeriod, PortHopping.defaultMaxPeriod);
      expect(plan.settleFor, PortHopping.defaultSettleFor);
    });

    test('is nothing at all while the switch is off', () {
      const range = ServerPortRange(ports: _band);

      expect(range.hopPlan, isNull);
    });

    test('is nothing for a fixed entrance, whatever the switch says', () {
      const range = ServerPortRange(
        ports: _band,
        selection: PortSelection.fixed,
        fixedPort: 20050,
        hopping: hopping,
      );

      expect(range.hopPlan, isNull);
    });

    test('is nothing for a band with nowhere to move inside', () {
      const range = ServerPortRange(
        ports: PortRange(20000, 20000),
        hopping: hopping,
      );

      expect(range.hopPlan, isNull);
    });

    test('is nothing for a cadence that is not one', () {
      for (final broken in <PortHopping>[
        PortHopping(enabled: true, minPeriod: const Duration(seconds: 1)),
        PortHopping(
          enabled: true,
          minPeriod: const Duration(seconds: 70),
          maxPeriod: const Duration(seconds: 25),
        ),
        PortHopping(enabled: true, maxPeriod: const Duration(hours: 1)),
        PortHopping(enabled: true, settleFor: const Duration(minutes: 5)),
        PortHopping(enabled: true, settleFor: Duration.zero),
      ]) {
        expect(
          ServerPortRange(ports: _band, hopping: broken).hopPlan,
          isNull,
          reason: '$broken',
        );
      }
    });
  });

  group('a cadence as somebody writes it', () {
    test('is two numbers and a dash, the way the band above it is', () {
      final periods = parseHopPeriods('25-70');

      expect(periods?.minPeriod, const Duration(seconds: 25));
      expect(periods?.maxPeriod, const Duration(seconds: 70));
      expect(
        parseHopPeriods(' 25 - 70 ')?.minPeriod,
        const Duration(seconds: 25),
      );
    });

    test('is nothing when it is not two numbers', () {
      for (final text in [
        '',
        '25',
        '25-',
        '-70',
        '25-70-90',
        'often',
        '25:70',
      ]) {
        expect(parseHopPeriods(text), isNull, reason: text);
      }
    });

    test('is nothing outside what a cadence may be', () {
      expect(parseHopPeriods('1-70'), isNull);
      expect(parseHopPeriods('70-25'), isNull);
      expect(parseHopPeriods('25-4000'), isNull);
    });
  });
}
