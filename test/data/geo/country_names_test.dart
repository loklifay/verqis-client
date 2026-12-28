import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/country_names.dart';

void main() {
  group('the country name tables', () {
    test('cover every language the application speaks', () {
      final languages = {
        for (final file in Directory('lib/l10n').listSync())
          if (RegExp(r'app_(\w+)\.arb$').firstMatch(file.path)
              case final match?)
            match.group(1),
      };

      expect(countryNameLanguages, languages);
      for (final language in languages) {
        expect(
          File('assets/country_names/$language.json').existsSync(),
          isTrue,
          reason: language,
        );
      }
    });

    test(
      'place every country in a subregion of one of the five continents',
      () {
        final regions = jsonDecode(
          File('assets/country_names/regions.json').readAsStringSync(),
        ) as Map<String, Object?>;
        final continents = regions['continents'] as Map<String, Object?>;
        final countries = regions['countries'] as Map<String, Object?>;
        final subregions = {
          for (final codes in continents.values) ...codes as List<Object?>,
        };
        final russian = jsonDecode(
          File('assets/country_names/ru.json').readAsStringSync(),
        ) as Map<String, Object?>;

        expect(continents.keys.toSet(), continentCodes.toSet());
        expect(countries['ru'], '151');
        expect(countries['us'], '021');
        expect(countries.values.toSet().difference(subregions), isEmpty);
        expect(russian['154'], 'Северная Европа');
      },
    );
  });

  group('a country', () {
    const names = CountryNames(
      names: {'de': 'Германия'},
      english: {'de': 'Germany', 'fr': 'France'},
      subregions: {'de': '155', 'fr': '155'},
      regions: {
        '150': ['154', '155'],
      },
    );

    test('is called in the language and falls back to English', () {
      expect(names.nameOf('de'), 'Германия');
      expect(names.nameOf('fr'), 'France');
      expect(names.nameOf('zz'), isNull);
    });

    test('lies in its subregion and on the continent holding it', () {
      expect(names.subregionOf('de'), '155');
      expect(names.continentOf('de'), '150');
      expect(names.continentOf('zz'), isNull);
    });

    test('is found by either name or by its code', () {
      expect(names.matches('de', 'герм'), isTrue);
      expect(names.matches('de', 'germ'), isTrue);
      expect(names.matches('de', 'de'), isTrue);
      expect(names.matches('de', 'fra'), isFalse);
    });

    test('is found by what people call it', () {
      expect(names.matches('us', 'сша'), isTrue);
      expect(names.matches('us', 'амер'), isTrue);
      expect(names.matches('gb', 'uk'), isTrue);
      expect(names.matches('us', 'с'), isFalse);
      expect(names.matches('de', 'сша'), isFalse);
    });
  });
}
