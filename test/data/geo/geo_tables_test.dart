import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';

import 'geo_archive_test.dart' show zipOf;
import 'geo_table_format_test.dart' show category, country, table;

String digestOf(List<int> bytes) => const DartSha256()
    .hashSync(bytes)
    .bytes
    .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
    .join();

/// A download as it lies on the disk before anything has read it.
DownloadedGeoTable saved(Directory into, String name, Uint8List bytes) {
  final file = File('${into.path}${Platform.pathSeparator}$name')
    ..writeAsBytesSync(bytes);
  return (path: file.path, release: '202609050329', digest: digestOf(bytes));
}

Uint8List everyDefaultCountry() => table(<Uint8List>[
  for (final code in defaultGeoipCountries)
    country(code.toUpperCase(), ranges: 2),
]);

Uint8List categories(List<String> codes) => table(<Uint8List>[
  for (final code in codes)
    category(code.toUpperCase(), names: const <List<String>>[<String>[]]),
]);

/// The categories as a release publishes them: one file inside an archive.
Uint8List archiveOf(Uint8List categories) => zipOf('dlc.dat', categories);

void main() {
  late Directory downloads;

  setUp(() => downloads = Directory.systemTemp.createTempSync('geo'));
  tearDown(() => downloads.deleteSync(recursive: true));

  Result<PreparedGeoTables> prepare({
    Uint8List? geoip,
    Uint8List? archive,
    String? geoipDigest,
    GeoSets? previous,
    Set<String> chosen = const <String>{},
    Set<String> named = const <String>{},
    Set<String> categoriesInUse = const <String>{'category-ads-all'},
  }) {
    final countryTable = saved(
      downloads,
      'geoip.dat',
      geoip ?? everyDefaultCountry(),
    );
    return prepareGeoTables(
      geoip: geoipDigest == null
          ? countryTable
          : (
              path: countryTable.path,
              release: countryTable.release,
              digest: geoipDigest,
            ),
      geosite: saved(
        downloads,
        'dlc.dat.zip',
        archive ?? archiveOf(categories(<String>['category-ads-all'])),
      ),
      downloadedAt: DateTime.utc(2026, 9, 17),
      previous: previous,
      chosen: chosen.isEmpty ? defaultGeoipCountries.toSet() : chosen,
      named: named,
      categories: categoriesInUse,
    );
  }

  test('a whole download becomes the tables the engines read', () {
    final prepared = prepare();

    final value = (prepared as Success<PreparedGeoTables>).value;
    expect(
      value.manifest.sets.countries,
      defaultGeoipCountries.toList()..sort(),
    );
    expect(value.manifest.sets.carriedCategories, <String>['category-ads-all']);
    expect(value.manifest.sets.prefixesOf('ru'), 2);
    expect(value.manifest.bytes, value.geoip.length + value.geosite.length);
    expect(value.manifest.geoipDigest, digestOf(value.geoip));
  });

  test('the table is cut to the chosen countries', () {
    final downloaded = table(<Uint8List>[
      ...defaultGeoipCountries.map(
        (code) => country(code.toUpperCase(), ranges: 1),
      ),
      country('US', ranges: 5),
    ]);

    final prepared = prepare(geoip: downloaded);

    final value = (prepared as Success<PreparedGeoTables>).value;
    expect(value.manifest.sets.knowsCountry('us'), isFalse);
    expect(value.geoip.length, lessThan(downloaded.length));
  });

  test('the release is remembered whole even though the file is cut', () {
    final downloaded = table(<Uint8List>[
      ...defaultGeoipCountries.map(
        (code) => country(code.toUpperCase(), ranges: 1),
      ),
      country('US', ranges: 5),
    ]);

    final value =
        (prepare(geoip: downloaded) as Success<PreparedGeoTables>).value;

    expect(value.manifest.sets.availableCountries, contains('us'));
    expect(value.manifest.sets.prefixesOf('us'), 5);
  });

  test('a country a rule names is kept beside the chosen ones', () {
    final downloaded = table(<Uint8List>[
      ...defaultGeoipCountries.map((code) => country(code.toUpperCase())),
      country('US', ranges: 5),
    ]);

    final value = (prepare(
      geoip: downloaded,
      named: const <String>{'us'},
    ) as Success<PreparedGeoTables>).value;

    expect(value.manifest.sets.knowsCountry('us'), isTrue);
  });

  test('a file that does not match its release is refused', () {
    final prepared = prepare(geoipDigest: '0' * 64);

    expect(
      (prepared as Failure<PreparedGeoTables>).failure,
      const GeoTablesFailure(GeoTablesFailureReason.digestMismatch),
    );
  });

  test('an archive that is not one is refused', () {
    final prepared = prepare(
      archive: Uint8List.fromList(utf8.encode('<html>404</html>')),
    );

    expect(
      (prepared as Failure<PreparedGeoTables>).failure,
      const GeoTablesFailure(GeoTablesFailureReason.malformed),
    );
  });

  test('an archive holding something that is not a table is refused', () {
    final prepared = prepare(
      archive: archiveOf(Uint8List.fromList(<int>[0x0A, 0x7f, 0x01])),
    );

    expect(
      (prepared as Failure<PreparedGeoTables>).failure,
      const GeoTablesFailure(GeoTablesFailureReason.malformed),
    );
  });

  test('tables missing a chosen country are refused and name it', () {
    final prepared = prepare(
      geoip: table(<Uint8List>[
        for (final code in defaultGeoipCountries.where((code) => code != 'ir'))
          country(code.toUpperCase(), ranges: 1),
      ]),
    );

    final failure =
        (prepared as Failure<PreparedGeoTables>).failure as GeoTablesFailure;
    expect(failure.reason, GeoTablesFailureReason.setsMissing);
    expect(failure.detail, 'geoip:ir');
  });

  test('a country nobody chose and the release lacks does not refuse it', () {
    final prepared = prepare(named: const <String>{'zz'});

    expect(prepared, isA<Success<PreparedGeoTables>>());
  });

  test('a category a rule uses may not disappear between snapshots', () {
    const previous = GeoSets(
      countries: <String>['ru'],
      categories: <String>['category-ads-all', 'google'],
    );

    final prepared = prepare(
      previous: previous,
      categoriesInUse: const <String>{'google'},
    );

    final failure =
        (prepared as Failure<PreparedGeoTables>).failure as GeoTablesFailure;
    expect(failure.detail, 'geosite:google');
  });

  test('a category nothing ever carried does not stop an update', () {
    const previous = GeoSets(
      countries: <String>['ru'],
      categories: <String>['category-ads-all'],
    );

    final prepared = prepare(
      previous: previous,
      categoriesInUse: const <String>{'never-existed'},
    );

    expect(prepared, isA<Success<PreparedGeoTables>>());
  });

  group('cutting the categories again', () {
    late PreparedGeoTables installed;

    setUp(() {
      installed = (prepare(
        archive: archiveOf(categories(<String>['category-ads-all', 'google'])),
      ) as Success<PreparedGeoTables>).value;
    });

    test('a category named later is cut in out of the kept archive', () {
      expect(installed.manifest.sets.carriesCategory('google'), isFalse);

      final rebuilt = rebuildGeoSite(
        archive: installed.archive,
        manifest: installed.manifest,
        categories: const <String>{'category-ads-all', 'google'},
      );

      final value =
          (rebuilt
                  as Success<({Uint8List geosite, GeoTablesManifest manifest})>)
              .value;
      expect(value.manifest.sets.carriesCategory('google'), isTrue);
      expect(value.manifest.geositeBytes, value.geosite.length);
      expect(value.manifest.geositeDigest, digestOf(value.geosite));
      expect(
        value.manifest.sets.categories,
        installed.manifest.sets.categories,
        reason: 'what the release offers does not change with the cut',
      );
    });

    test('an archive that rotted on disk is refused rather than trusted', () {
      final rebuilt = rebuildGeoSite(
        archive: Uint8List.fromList(<int>[...installed.archive, 0]),
        manifest: installed.manifest,
        categories: const <String>{'google'},
      );

      expect(
        (rebuilt as Failure<({Uint8List geosite, GeoTablesManifest manifest})>)
            .failure,
        const GeoTablesFailure(GeoTablesFailureReason.digestMismatch),
      );
    });
  });

  test('the manifest reads back as what was written', () {
    final prepared = prepare();
    final manifest = (prepared as Success<PreparedGeoTables>).value.manifest;

    final read = GeoTablesManifest.fromJson(
      jsonDecode(jsonEncode(manifest.toJson())),
    );

    expect(read?.downloadedAt, manifest.downloadedAt);
    expect(read?.geoipDigest, manifest.geoipDigest);
    expect(read?.archiveDigest, manifest.archiveDigest);
    expect(read?.sets.countries, manifest.sets.countries);
    expect(read?.sets.availableCountries, manifest.sets.availableCountries);
    expect(read?.sets.categories, manifest.sets.categories);
    expect(read?.sets.carriedCategories, manifest.sets.carriedCategories);
    expect(read?.sets.prefixes, manifest.sets.prefixes);
    expect(read?.bytes, manifest.bytes);
    expect(read?.archiveBytes, manifest.archiveBytes);
  });

  test('a manifest of another shape reads as no tables at all', () {
    expect(GeoTablesManifest.fromJson(<String, Object?>{'format': 99}), isNull);
    expect(GeoTablesManifest.fromJson('not a manifest'), isNull);
  });
}
