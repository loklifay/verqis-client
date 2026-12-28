// Fetches the real country and category tables from github.com (24 MB) and
// cuts them down as a device does. Sizes and timings are printed, not asserted:
//   LIVE_GEO=1 flutter test test_live/geo_live_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/geo/geo_download.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';

bool get _asked => Platform.environment['LIVE_GEO'] == '1';

String _mb(int bytes) => '${(bytes / 1000000).toStringAsFixed(2)} MB';

void main() {
  late Directory into;

  setUp(() => into = Directory.systemTemp.createTempSync('geo-live'));
  tearDown(() => into.deleteSync(recursive: true));

  test(
    'the releases are fetched, verified and cut down',
    () async {
      final clock = Stopwatch()..start();
      var last = 0;
      final downloaded = await GithubGeoTablesDownloader().download(
        into,
        onProgress: (received, total) => last = received,
      );
      final fetched = clock.elapsedMilliseconds;

      expect(
        downloaded,
        isA<Success<DownloadedGeoTables>>(),
        reason: 'the releases did not come over',
      );
      final tables = (downloaded as Success<DownloadedGeoTables>).value;
      final geoipBytes = File(tables.geoip.path).lengthSync();
      final archiveBytes = File(tables.geosite.path).lengthSync();

      clock.reset();
      final prepared = prepareGeoTables(
        geoip: tables.geoip,
        geosite: tables.geosite,
        downloadedAt: DateTime.now(),
        previous: null,
        chosen: defaultGeoipCountries.toSet(),
        named: const <String>{},
        categories: const <String>{'category-ads-all'},
      );
      final read = clock.elapsedMilliseconds;

      expect(prepared, isA<Success<PreparedGeoTables>>());
      final value = (prepared as Success<PreparedGeoTables>).value;
      final sets = value.manifest.sets;

      for (final code in defaultGeoipCountries) {
        expect(sets.knowsCountry(code), isTrue, reason: code);
      }
      expect(sets.carriesCategory('category-ads-all'), isTrue);
      expect(
        sets.availableCountries.length,
        greaterThan(sets.countries.length),
      );
      expect(
        sets.categories.length,
        greaterThan(sets.carriedCategories.length),
      );

      clock.reset();
      final rebuilt = rebuildGeoSite(
        archive: value.archive,
        manifest: value.manifest,
        categories: const <String>{'category-ads-all', 'google'},
      );
      final cut = clock.elapsedMilliseconds;
      expect(rebuilt, isA<Success<Object?>>());

      stdout
        ..writeln('fetched   ${_mb(geoipBytes + archiveBytes)} in $fetched ms')
        ..writeln('  geoip   ${_mb(geoipBytes)} → ${_mb(value.geoip.length)}')
        ..writeln(
          '  archive ${_mb(archiveBytes)} → ${_mb(value.geosite.length)}',
        )
        ..writeln('  kept    ${_mb(value.manifest.storedBytes)} on disk')
        ..writeln('progress  reported $last bytes')
        ..writeln('read      $read ms, rebuilt $cut ms')
        ..writeln(
          'sets      ${sets.countries.length} of '
          '${sets.availableCountries.length} countries, '
          '${sets.carriedCategories.length} of '
          '${sets.categories.length} categories',
        );
    },
    timeout: const Timeout(Duration(minutes: 5)),
    skip: !_asked,
  );
}
