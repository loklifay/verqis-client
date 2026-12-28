import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/server/premium_account.dart';

const List<PremiumCountry> _countries = [
  PremiumCountry(code: 'nl', name: 'Нидерланды'),
  PremiumCountry(code: 'de-fra', name: 'Германия, Франкфурт'),
  PremiumCountry(code: 'fi', name: 'Финляндия'),
];

List<String> _codes(List<PremiumCountry> countries) => [
  for (final country in countries) country.code,
];

void main() {
  group('searching the countries', () {
    test('finds by a part of the name or of the code', () {
      expect(_codes(searchPremiumCountries(_countries, ' франк')), ['de-fra']);
      expect(_codes(searchPremiumCountries(_countries, 'NL')), ['nl']);
    });

    test('an empty query keeps them all in their order', () {
      expect(_codes(searchPremiumCountries(_countries, '  ')), [
        'nl',
        'de-fra',
        'fi',
      ]);
    });

    test('a query typed on the other layout finds the same', () {
      expect(_codes(searchPremiumCountries(_countries, 'aby')), ['fi']);
    });

    test('nothing matching finds nothing', () {
      expect(searchPremiumCountries(_countries, 'japan'), isEmpty);
    });
  });

  test('places under one flag are named together, each flag once', () {
    const account = PremiumAccount(
      countries: [
        PremiumCountry(code: 'us-east', name: 'США Восток', flag: 'us'),
        PremiumCountry(code: 'nl', name: 'Нидерланды'),
        PremiumCountry(code: 'us-west', name: 'США Запад', flag: 'us'),
      ],
    );

    expect(account.namesByFlag, {
      'us': 'США Восток, США Запад',
      'nl': 'Нидерланды',
    });
  });
}
