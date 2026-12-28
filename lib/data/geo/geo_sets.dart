import 'package:meta/meta.dart';

import '../../domain/traffic/traffic_rule.dart';

/// The core rejects a whole config over one set its file lacks, so only sets
/// the trimmed tables can serve are offered.
@immutable
final class GeoSets {
  const GeoSets({
    required this.countries,
    required this.categories,
    this.carriedCategories = const <String>[],
    this.availableCountries = const <String>[],
    this.prefixes = const <String, int>{},
  });

  static const GeoSets empty = GeoSets(
    countries: <String>[],
    categories: <String>[],
  );

  /// Only what the device's table carries: a dropped country needs the whole
  /// 23 MB `geoip.dat` again.
  final List<String> countries;

  /// Everything the release carries: the kept archive lets a new category be
  /// cut in locally.
  final List<String> categories;

  final List<String> carriedCategories;

  final List<String> availableCountries;

  /// Address ranges per country: on the WireGuard family each is a route, and
  /// one rule about Russia is 22 739 of them.
  final Map<String, int> prefixes;

  bool knowsCountry(String code) => countries.contains(normalizeGeoCode(code));

  bool knowsCategory(String code) =>
      categories.contains(normalizeGeoCode(code));

  /// Whether the tables name [code] at all, null while they were not read.
  /// The core takes `category@a@b` as every attribute at once, and the tables
  /// count each attribute alone, so each is asked of its category.
  bool? names(RuleKind kind, String code) {
    final normalized = normalizeGeoCode(code);
    switch (kind) {
      case RuleKind.geoip:
        if (countries.isEmpty) return null;
        return countries.contains(normalized);
      case RuleKind.geosite:
        if (categories.isEmpty) return null;
        final [base, ...attributes] = normalized.split('@');
        return categories.contains(base) &&
            attributes.every(
              (attribute) => categories.contains('$base@$attribute'),
            );
      case _:
        return true;
    }
  }

  /// The first set of [codes] the tables do not name, with its kind.
  ({RuleKind kind, String code})? firstUnnamed(
    ({Set<String> countries, Set<String> categories}) codes,
  ) {
    for (final code in codes.countries) {
      if (names(RuleKind.geoip, code) == false) {
        return (kind: RuleKind.geoip, code: code);
      }
    }
    for (final code in codes.categories) {
      if (names(RuleKind.geosite, code) == false) {
        return (kind: RuleKind.geosite, code: code);
      }
    }
    return null;
  }

  /// False means a rebuild is needed before a session with the rule is raised.
  bool carriesCategory(String code) =>
      carriedCategories.contains(normalizeGeoCode(code));

  int prefixesOf(String code) => prefixes[normalizeGeoCode(code)] ?? 0;
}

/// Tables spell codes in upper case, rules in lower.
String normalizeGeoCode(String code) => code.trim().toLowerCase();

/// `google@ads` lives in the record of `google`, which the table must carry.
String geoCategoryOf(String code) {
  final normalized = normalizeGeoCode(code);
  final at = normalized.indexOf('@');
  return at < 0 ? normalized : normalized.substring(0, at);
}
