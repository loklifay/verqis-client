import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a split position', () {
    test('is a number or a landmark, the way the router spells them', () {
      for (final position in [
        '1',
        '-3',
        'midsld',
        'MidSld',
        'host+1',
        'endhost-4',
        'method+2',
        'sld',
      ]) {
        expect(
          dpiPositionProblem(position),
          isNull,
          reason: 'refused $position',
        );
      }
    });

    test('is refused when it is neither', () {
      for (final position in ['', 'sniext', 'midsld+', 'host+x', 'nowhere']) {
        expect(
          dpiPositionProblem(position),
          isNotNull,
          reason: 'accepted $position',
        );
      }
    });
  });

  group('a strategy', () {
    test('is empty until something is asked of a payload', () {
      expect(DpiStrategy.none.isEmpty, isTrue);
      expect(
        const DpiStrategy(tls: DpiStream(split: ['midsld'])).isEmpty,
        isFalse,
      );
      expect(const DpiStrategy(datagram: DpiFake()).isEmpty, isFalse);
    });

    test('is empty when only the numbers beside the cut are set', () {
      expect(const DpiStrategy(tls: DpiStream(hops: 4)).isEmpty, isTrue);
    });

    test('compares by value, positions included', () {
      expect(
        const DpiStrategy(tls: DpiStream(split: ['1', 'midsld'])),
        const DpiStrategy(tls: DpiStream(split: ['1', 'midsld'])),
      );
      expect(
        const DpiStrategy(tls: DpiStream(split: ['1'])),
        isNot(const DpiStrategy(tls: DpiStream(split: ['midsld']))),
      );
    });
  });
}
