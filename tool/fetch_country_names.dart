// Fetches the names of countries in every language the application speaks.
//
//   dart run tool/fetch_country_names.dart

import 'dart:convert';
import 'dart:io';

import 'fetch_common.dart';
import 'script_support.dart';

const String cldrVersion = '48.2.0';

const String directory = 'assets/country_names';

const String licence = 'tool/licenses/unicode-cldr.txt';

const List<String> locales = <String>[
  'ar', 'de', 'en', 'es', 'fa', 'fr', 'hi', 'id', 'ja', 'ko', //
  'my', 'pl', 'pt', 'ru', 'tr', 'uk', 'ur', 'vi', 'zh',
];

/// The five continents of the UN M49 scheme CLDR follows.
const List<String> continents = <String>['002', '019', '142', '150', '009'];

final RegExp _country = RegExp(r'^[A-Z]{2}$');

Uri _file(String package, String path) =>
    Uri.https('cdn.jsdelivr.net', '/npm/$package@$cldrVersion/$path');

Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    fail('Usage: dart run tool/fetch_country_names.dart');
  }
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }
  await Directory(directory).create(recursive: true);

  final client = HttpClient();
  try {
    final containment = await _json(
      client,
      _file('cldr-core', 'supplemental/territoryContainment.json'),
    );
    final regions = _regions(containment);
    final areas = {
      ...continents,
      for (final subregions in regions.continents.values) ...subregions,
    };

    for (final locale in locales) {
      final document = await _json(
        client,
        _file('cldr-localenames-full', 'main/$locale/territories.json'),
      );
      final names = _territories(document, locale);
      final kept = <String, String>{
        for (final MapEntry(:key, :value) in names.entries)
          if (_country.hasMatch(key) || areas.contains(key.toLowerCase()))
            key.toLowerCase(): value,
      };
      await _write('$directory/$locale.json', kept);
    }

    await _writeJson('$directory/regions.json', {
      'continents': regions.continents,
      'countries': _sorted(regions.countries),
    });

    final text = await download(
      _file('cldr-localenames-full', 'LICENSE'),
      httpClient: client,
    );
    await File(licence).writeAsBytes(text, flush: true);
  } finally {
    client.close();
  }
  stdout.writeln(
    '${locales.length} languages and the M49 regions in $directory, '
    'CLDR $cldrVersion',
  );
}

Future<Object?> _json(HttpClient client, Uri uri) async =>
    jsonDecode(utf8.decode(await download(uri, httpClient: client)));

Map<String, String> _territories(Object? document, String locale) {
  final names = switch (document) {
    {'main': final Map<String, Object?> main} => switch (main[locale]) {
      {'localeDisplayNames': {'territories': final Map<String, Object?> map}} =>
        map,
      _ => null,
    },
    _ => null,
  };
  if (names == null) fail('No territories in the CLDR names of $locale');
  return {
    for (final MapEntry(:key, :value) in names.entries)
      if (value case final String name) key: name,
  };
}

/// Groupings such as the EU and the UN are skipped.
({Map<String, List<String>> continents, Map<String, String> countries})
_regions(Object? document) {
  final tree = switch (document) {
    {
      'supplemental': {'territoryContainment': final Map<String, Object?> map},
    } =>
      map,
    _ => fail('No territory containment in CLDR'),
  };
  List<String> inside(String code) => switch (tree[code]) {
    {'_contains': final List<Object?> codes} => [
      for (final code in codes)
        if (code case final String child) child,
    ],
    _ => const [],
  };

  final countries = <String, String>{};
  void walk(String subregion, String code) {
    for (final child in inside(code)) {
      if (inside(child).isEmpty) {
        countries[child.toLowerCase()] = subregion;
      } else {
        walk(subregion, child);
      }
    }
  }

  final subregions = <String, List<String>>{};
  for (final continent in continents) {
    for (final child in inside(continent)) {
      if (inside(child).isEmpty) fail('$child lies on $continent directly');
      (subregions[continent] ??= []).add(child.toLowerCase());
      walk(child.toLowerCase(), child);
    }
  }
  return (continents: subregions, countries: countries);
}

Map<String, String> _sorted(Map<String, String> values) => Map.fromEntries(
  values.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
);

Future<void> _write(String path, Map<String, String> values) =>
    _writeJson(path, _sorted(values));

Future<void> _writeJson(String path, Object values) => File(path).writeAsString(
  '${const JsonEncoder.withIndent(' ').convert(values)}\n',
  flush: true,
);
