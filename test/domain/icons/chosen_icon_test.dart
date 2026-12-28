import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ChosenIcon', () {
    test('every symbol survives the round trip', () {
      for (final symbol in IconSymbol.values) {
        final icon = SymbolIcon(symbol);
        expect(ChosenIcon.parse(icon.storedValue), icon);
      }
    });

    test('a flag survives the round trip and keeps its country', () {
      const icon = FlagIcon('de');

      expect(icon.storedValue, 'flag:de');
      expect(ChosenIcon.parse('flag:de'), icon);
      expect(ChosenIcon.parse('flag:DE'), icon);
    });

    test('a country code is only a flag when it says so', () {
      expect(ChosenIcon.parse('is'), isNull);
      expect(ChosenIcon.parse('flag:is'), const FlagIcon('is'));
    });

    test('a flag is read only from the first two letters of the name', () {
      expect(flagOfName('🇺🇸 New York'), const FlagIcon('us'));
      expect(flagOfName('New York 🇺🇸'), isNull);
      expect(flagOfName(''), isNull);
    });

    test('anything this build does not know reads as no icon', () {
      for (final value in const [null, '', 'nebula', 'flag:', 'flag:deu']) {
        expect(ChosenIcon.parse(value), isNull, reason: '$value');
      }
    });
  });
}
