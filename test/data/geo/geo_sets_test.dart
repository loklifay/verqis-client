import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

const GeoSets _sets = GeoSets(
  countries: ['ru', 'de'],
  categories: ['google', 'google@ads', 'google@cn', 'github'],
  availableCountries: ['ru', 'de', 'us'],
);

void main() {
  group('a set the tables name', () {
    test('is a category or a country on this device', () {
      expect(_sets.names(RuleKind.geosite, 'GitHub'), isTrue);
      expect(_sets.names(RuleKind.geoip, 'de'), isTrue);
      expect(_sets.names(RuleKind.geoip, 'us'), isFalse);
      expect(_sets.names(RuleKind.geosite, 'gitlab'), isFalse);
    });

    test('by attribute holds only where every attribute has names', () {
      expect(_sets.names(RuleKind.geosite, 'google@ads'), isTrue);
      expect(_sets.names(RuleKind.geosite, 'google@ads@cn'), isTrue);
      expect(_sets.names(RuleKind.geosite, 'github@ads'), isFalse);
      expect(_sets.names(RuleKind.geosite, 'google@ads@ru'), isFalse);
    });

    test('is not judged before the tables were read', () {
      expect(GeoSets.empty.names(RuleKind.geosite, 'anything'), isNull);
      expect(GeoSets.empty.names(RuleKind.geoip, 'xx'), isNull);
      expect(_sets.names(RuleKind.domain, 'example.org'), isTrue);
    });

    test('the first one missing is named with its kind', () {
      expect(
        _sets.firstUnnamed((
          countries: {'ru', 'us'},
          categories: {'github@ads'},
        )),
        (kind: RuleKind.geoip, code: 'us'),
      );
      expect(
        _sets.firstUnnamed((countries: {'ru'}, categories: {'google@cn'})),
        isNull,
      );
    });
  });
}
