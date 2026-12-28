import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';

PreparedGeoTables tables({String release = '202609050329', int size = 4}) {
  final geoip = Uint8List.fromList(List<int>.filled(size, 1));
  final geosite = Uint8List.fromList(List<int>.filled(size, 2));
  final archive = Uint8List.fromList(List<int>.filled(size * 2, 3));
  return PreparedGeoTables(
    geoip: geoip,
    geosite: geosite,
    archive: archive,
    manifest: GeoTablesManifest(
      downloadedAt: DateTime.utc(2026, 9, 17),
      geoipRelease: release,
      geositeRelease: release,
      geoipDigest: 'a' * 64,
      geositeDigest: 'b' * 64,
      archiveDigest: 'c' * 64,
      geoipBytes: geoip.length,
      geositeBytes: geosite.length,
      archiveBytes: archive.length,
      sets: const GeoSets(countries: <String>['ru'], categories: <String>[]),
    ),
  );
}

void main() {
  late Directory root;
  late GeoTablesStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('geo-store');
    store = GeoTablesStore(() async => root);
  });
  tearDown(() => root.deleteSync(recursive: true));

  File stored(String name) => File(
    '${root.path}${Platform.pathSeparator}geo'
    '${Platform.pathSeparator}$name',
  );

  test('a device with no tables says so', () async {
    expect(await store.read(), isNull);
    expect(await store.readTables(), isNull);
  });

  test('the tables land under the names the engines open', () async {
    final prepared = tables();

    expect(await store.install(prepared), isA<Success<void>>());

    expect(stored('geoip.dat').readAsBytesSync(), prepared.geoip);
    expect(stored('geosite.dat').readAsBytesSync(), prepared.geosite);
    final read = await store.read();
    expect(read?.geoipRelease, prepared.manifest.geoipRelease);
    expect((await store.readTables())?.geoip, prepared.geoip);
  });

  test('the archive the categories came in is kept beside them', () async {
    final prepared = tables();

    await store.install(prepared);

    expect(stored('dlc.dat.zip').readAsBytesSync(), prepared.archive);
    expect(await store.readArchive(), prepared.archive);
  });

  test('a set installed without an archive says it has none', () async {
    await store.install(tables());
    stored('dlc.dat.zip').deleteSync();

    expect(await store.readArchive(), isNull);
    expect(
      await store.read(),
      isNotNull,
      reason: 'the tables are whole; only the way to cut them again is gone',
    );
  });

  test('a rebuilt categories table replaces only itself', () async {
    final prepared = tables();
    await store.install(prepared);
    final rebuilt = Uint8List.fromList(<int>[9, 9, 9]);

    final result = await store.replaceGeoSite(
      rebuilt,
      prepared.manifest.withGeoSite(
        table: rebuilt,
        carried: const <String>['google'],
      ),
    );

    expect(result, isA<Success<void>>());
    expect(stored('geosite.dat').readAsBytesSync(), rebuilt);
    expect(stored('geoip.dat').readAsBytesSync(), prepared.geoip);
    expect(stored('dlc.dat.zip').readAsBytesSync(), prepared.archive);
    final read = await store.read();
    expect(read?.sets.carriedCategories, <String>['google']);
    expect(read?.geositeBytes, rebuilt.length);
  });

  test('a new snapshot replaces the old one whole', () async {
    await store.install(tables(size: 8));
    await store.install(tables(release: '202609120000', size: 4));

    expect((await store.read())?.geoipRelease, '202609120000');
    expect(stored('geoip.dat').lengthSync(), 4);
    expect(
      Directory('${root.path}${Platform.pathSeparator}geo.partial')
          .existsSync(),
      isFalse,
    );
    expect(
      Directory('${root.path}${Platform.pathSeparator}geo.old').existsSync(),
      isFalse,
    );
  });

  test('a swap stopped between its renames keeps the old set', () async {
    await store.install(tables(size: 8));
    final place = '${root.path}${Platform.pathSeparator}geo';
    Directory(place).renameSync('$place.old');
    Directory('$place.partial').createSync();

    expect((await store.read())?.geoipRelease, '202609050329');
    expect(stored('geoip.dat').lengthSync(), 8);

    await store.install(tables(release: '202609120000', size: 4));
    expect((await store.read())?.geoipRelease, '202609120000');
  });

  test('a set that cannot come back yet outlives the next install', () async {
    await store.install(tables(size: 8));
    final place = '${root.path}${Platform.pathSeparator}geo';
    Directory(place).renameSync('$place.old');
    final obstacle = File(place)..writeAsStringSync('in the way');

    expect(
      await store.install(tables(release: '202609120000', size: 4)),
      isA<Failure<void>>(),
    );
    expect(Directory('$place.old').existsSync(), isTrue);

    obstacle.deleteSync();
    expect((await store.read())?.geoipRelease, '202609050329');
    expect(stored('geoip.dat').lengthSync(), 8);
    await store.install(tables(release: '202609120000', size: 4));
    expect((await store.read())?.geoipRelease, '202609120000');
  });

  test('removing after a stopped swap leaves nothing to restore', () async {
    await store.install(tables());
    final place = '${root.path}${Platform.pathSeparator}geo';
    Directory(place).renameSync('$place.old');

    expect(await store.remove(), isA<Success<void>>());

    expect(await store.read(), isNull);
    expect(Directory('$place.old').existsSync(), isFalse);
  });

  test('tables without a manifest read as none at all', () async {
    await store.install(tables());
    stored('manifest.json').deleteSync();

    expect(await store.read(), isNull);
  });

  test('a table missing beside its manifest reads as none at all', () async {
    await store.install(tables());
    stored('geosite.dat').deleteSync();

    expect(await store.read(), isNull);
  });

  test('removing leaves nothing and may be repeated', () async {
    await store.install(tables());

    for (var attempt = 0; attempt < 2; attempt++) {
      expect(await store.remove(), isA<Success<void>>());
      expect(await store.read(), isNull);
    }
    expect(
      Directory('${root.path}${Platform.pathSeparator}geo').existsSync(),
      isFalse,
    );
  });
}
