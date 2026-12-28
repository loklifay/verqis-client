import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../core/text/search_fold.dart';
import 'country_aliases.dart';

part 'country_names.g.dart';

const AppLogger _logger = AppLogger('geo');

/// The languages `tool/fetch_country_names.dart` wrote, any other reads English.
const Set<String> countryNameLanguages = {
  'ar', 'de', 'en', 'es', 'fa', 'fr', 'hi', 'id', 'ja', 'ko', //
  'my', 'pl', 'pt', 'ru', 'tr', 'uk', 'ur', 'vi', 'zh',
};

/// The continents of the UN M49 scheme, in the order a list shows them.
const List<String> continentCodes = ['150', '142', '019', '002', '009'];

/// Country names in one language and in English, and where each lies in the
/// UN M49 scheme, from the Unicode CLDR. Codes are lower case, a region is
/// named by its M49 number beside the countries.
@immutable
final class CountryNames {
  const CountryNames({
    required this.names,
    required this.english,
    required this.subregions,
    required this.regions,
  });

  static const CountryNames none = CountryNames(
    names: {},
    english: {},
    subregions: {},
    regions: {},
  );

  final Map<String, String> names;
  final Map<String, String> english;

  /// The M49 subregion of each country.
  final Map<String, String> subregions;

  /// Each of [continentCodes] with its subregions, in the order CLDR lists them.
  final Map<String, List<String>> regions;

  String? nameOf(String code) => names[code] ?? english[code];

  /// Null for a code CLDR places in none.
  String? subregionOf(String code) => subregions[code];

  /// One of [continentCodes], or null for a code CLDR places on none.
  String? continentOf(String code) {
    final subregion = subregions[code];
    if (subregion == null) return null;
    for (final MapEntry(:key, :value) in regions.entries) {
      if (value.contains(subregion)) return key;
    }
    return null;
  }

  List<String> subregionsOf(String continent) => regions[continent] ?? const [];

  /// Typed in either language, as people call it, or the code itself. [needle]
  /// is folded by [foldForSearch].
  bool matches(String code, String needle) {
    if (needle.isEmpty || code.contains(needle)) return true;
    if (isCountryNickname(code, needle)) return true;
    return foldForSearch(names[code] ?? '').contains(needle) ||
        foldForSearch(english[code] ?? '').contains(needle);
  }
}

/// Kept alive: the screen reopens often, and the tables never change.
@Riverpod(keepAlive: true)
Future<CountryNames> countryNames(Ref ref, String language) async {
  final chosen = countryNameLanguages.contains(language) ? language : 'en';
  try {
    final names = await _table('assets/country_names/$chosen.json');
    final regions = await _json('assets/country_names/regions.json');
    return CountryNames(
      names: names,
      english: chosen == 'en'
          ? names
          : await _table('assets/country_names/en.json'),
      subregions: _strings(regions['countries']),
      regions: {
        if (regions['continents'] case final Map<String, Object?> continents)
          for (final MapEntry(:key, :value) in continents.entries)
            if (value case final List<Object?> subregions)
              key: [
                for (final subregion in subregions)
                  if (subregion case final String code) code,
              ],
      },
    );
  } on Object catch (error, stackTrace) {
    // The codes still stand in for the names: the list stays usable.
    _logger.warning('The country names would not load', error, stackTrace);
    return CountryNames.none;
  }
}

Future<Map<String, String>> _table(String asset) async =>
    _strings(await _json(asset));

Future<Map<String, Object?>> _json(String asset) async =>
    switch (jsonDecode(await rootBundle.loadString(asset))) {
      final Map<String, Object?> map => map,
      _ => const {},
    };

Map<String, String> _strings(Object? decoded) => {
  if (decoded case final Map<String, Object?> map)
    for (final MapEntry(:key, :value) in map.entries)
      if (value case final String name) key: name,
};
