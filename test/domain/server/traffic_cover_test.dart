import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:flutter_test/flutter_test.dart';

const TrafficCover _steady = TrafficCover(mode: CoverMode.steady);
const TrafficCover _quiet = TrafficCover(mode: CoverMode.quiet);

void main() {
  group('what a profile is allowed to be', () {
    test(
      'the default is off, and off is what it stays until somebody says',
      () {
        expect(const TrafficCover().mode, CoverMode.off);
        expect(const TrafficCover().isEnabled, isFalse);
      },
    );

    test('the defaults of a profile somebody turned on are sendable', () {
      expect(_quiet.isValid, isTrue);
      expect(_steady.isValid, isTrue);
    });

    test('a band whose floor is above its ceiling is not a band', () {
      expect(_steady.copyWith(minSize: 900, maxSize: 200).isValid, isFalse);
      expect(
        _steady
            .copyWith(
              minPeriod: const Duration(seconds: 2),
              maxPeriod: const Duration(milliseconds: 200),
            )
            .isValid,
        isFalse,
      );
    });

    test('a packet outside what either platform accepts is refused', () {
      expect(_steady.copyWith(minSize: minimumCoverSize - 1).isValid, isFalse);
      expect(_steady.copyWith(maxSize: maximumCoverSize + 1).isValid, isFalse);
    });

    test('a cadence outside what either platform accepts is refused', () {
      expect(
        _steady
            .copyWith(
              minPeriod: minimumCoverPeriod - const Duration(milliseconds: 1),
            )
            .isValid,
        isFalse,
      );
      expect(
        _steady
            .copyWith(
              maxPeriod: maximumCoverPeriod + const Duration(seconds: 1),
            )
            .isValid,
        isFalse,
      );
    });

    test('silence is only read where it means something', () {
      expect(_steady.copyWith(quietFor: Duration.zero).isValid, isTrue);
      expect(_quiet.copyWith(quietFor: Duration.zero).isValid, isFalse);
      expect(
        _quiet
            .copyWith(quietFor: maximumCoverQuiet + const Duration(seconds: 1))
            .isValid,
        isFalse,
      );
    });
  });

  group('what an hour of it costs', () {
    test('both directions of the mean packet at the mean cadence', () {
      const cover = TrafficCover(
        mode: CoverMode.steady,
        minSize: 100,
        maxSize: 300,
        minPeriod: Duration(milliseconds: 500),
        maxPeriod: Duration(milliseconds: 1500),
      );

      // 3600 packets an hour, 200 bytes each, and an echo reply of the same size.
      expect(cover.bytesPerHour, 3600 * 200 * 2);
    });

    test('a profile nobody turned on costs nothing', () {
      expect(const TrafficCover().bytesPerHour, 0);
    });

    test('a profile that cannot be sent costs nothing either', () {
      expect(_steady.copyWith(minSize: 5000, maxSize: 6000).bytesPerHour, 0);
    });
  });

  group('reading a band off the screen', () {
    test('two numbers and a dash', () {
      expect(parseCoverBand('128-1024'), (from: 128, to: 1024));
      expect(parseCoverBand(' 150 - 850 '), (from: 150, to: 850));
    });

    test('anything else is nothing', () {
      for (final text in ['128', '', '128-', '-1024', '1024-128', 'a-b']) {
        expect(parseCoverBand(text), isNull, reason: text);
      }
    });
  });

  group('what the platforms report back', () {
    test('the tri-state comes back as it was sent', () {
      expect(CoverReach.fromCode(0), CoverReach.unknown);
      expect(CoverReach.fromCode(1), CoverReach.answering);
      expect(CoverReach.fromCode(2), CoverReach.silent);
    });

    test('a number nobody defined is nothing to say', () {
      expect(CoverReach.fromCode(7), CoverReach.unknown);
    });
  });

  group('the wire name of a mode', () {
    test('survives the round trip', () {
      for (final mode in CoverMode.values) {
        expect(CoverMode.fromWireName(mode.wireName), mode);
      }
    });

    test('a word nobody spells is not a mode', () {
      expect(CoverMode.fromWireName('Steady'), isNull);
      expect(CoverMode.fromWireName(''), isNull);
    });
  });
}
