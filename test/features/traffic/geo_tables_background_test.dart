import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/geo/geo_download.dart'
    show DownloadedGeoTables, GeoReleaseTags, GeoTablesDownloader;
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/traffic/geo_tables_background.dart';
import 'package:verqis_client/features/traffic/geo_tables_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/desktop/test_service.dart';
import '../../data/geo/geo_archive_test.dart' show zipOf;
import '../../data/geo/geo_table_format_test.dart'
    show category, country, table;
import '../../data/geo/geo_tables_test.dart' show digestOf;
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String _installedRelease = '202609050329';

Uint8List _countries() => table(<Uint8List>[
  for (final code in defaultGeoipCountries)
    country(code.toUpperCase(), ranges: 1),
]);

Uint8List _categories() => table(<Uint8List>[
  category('CATEGORY-ADS-ALL', names: const <List<String>>[<String>[]]),
]);

DownloadedGeoTable _written(
  Directory into,
  String name,
  Uint8List bytes,
  String release,
) {
  final file = File('${into.path}${Platform.pathSeparator}$name')
    ..writeAsBytesSync(bytes);
  return (path: file.path, release: release, digest: digestOf(bytes));
}

/// Publishes [tags] as the latest and lands what it is asked for.
final class _Releases implements GeoTablesDownloader {
  _Releases(this.tags, {this.failure});

  final GeoReleaseTags tags;
  final AppFailure? failure;
  int lookups = 0;
  final List<GeoReleaseTags?> downloads = <GeoReleaseTags?>[];

  @override
  Future<Result<GeoReleaseTags>> latest() async {
    lookups++;
    return Result<GeoReleaseTags>.success(tags);
  }

  @override
  Future<Result<DownloadedGeoTables>> download(
    Directory into, {
    required void Function(int received, int total) onProgress,
    GeoReleaseTags? releases,
  }) async {
    downloads.add(releases);
    if (failure case final AppFailure failed) {
      return Result<DownloadedGeoTables>.failure(failed);
    }
    final pinned = releases ?? tags;
    return Result<DownloadedGeoTables>.success((
      geoip: _written(into, 'geoip.dat', _countries(), pinned.geoip),
      geosite: _written(
        into,
        'dlc.dat.zip',
        zipOf('dlc.dat', _categories()),
        pinned.geosite,
      ),
    ));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late Directory support;
  late _Releases releases;

  const newer = (geoip: '202612100000', geosite: '20261211093012');

  Future<void> start({
    bool enabled = true,
    GeoReleaseTags tags = newer,
    AppFailure? failure,
    DateTime? installedAt,
    NetworkTransport transport = NetworkTransport.wifi,
    bool metered = false,
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    support = Directory.systemTemp.createTempSync('geo-background');
    releases = _Releases(tags, failure: failure);
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setBool(geoBackgroundUpdateKey, enabled);
    final store = GeoTablesStore(() async => support);
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(
          channel: channel,
          client: ServiceClient(FakeService().connect),
          status: ServiceStatus.unavailable,
        ).overrides,
        ...TestStores(geoTables: store).overrides,
        geoTablesDownloaderProvider.overrideWithValue(releases),
        serviceGeoTablesProvider.overrideWithValue(null),
        currentNetworkProvider.overrideWith(
          (ref) async => (
            fingerprint: NetworkFingerprint(transport: transport),
            name: null,
            metered: metered,
            routerMac: null,
          ),
        ),
      ],
    );

    final scratch = Directory.systemTemp.createTempSync('geo-installed');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final prepared = prepareGeoTables(
      geoip: _written(scratch, 'geoip.dat', _countries(), _installedRelease),
      geosite: _written(
        scratch,
        'dlc.dat.zip',
        zipOf('dlc.dat', _categories()),
        _installedRelease,
      ),
      downloadedAt: installedAt ?? DateTime.utc(2026, 9, 20),
      previous: null,
      chosen: defaultGeoipCountries.toSet(),
      named: const <String>{},
      categories: const <String>{'category-ads-all'},
    );
    await store.install((prepared as Success<PreparedGeoTables>).value);
    await container.read(installedGeoTablesProvider.future);
  }

  tearDown(() async {
    container.dispose();
    await channel.dispose();
    support.deleteSync(recursive: true);
  });

  Future<void> check() =>
      container.read(geoTablesBackgroundProvider.notifier).checkIfDue();

  GeoBackgroundState background() =>
      container.read(geoTablesBackgroundProvider);

  Future<GeoTablesManifest?> onDisk() =>
      container.read(geoTablesStoreProvider).read();

  test('switched off, the network is not asked', () async {
    await start(enabled: false);

    await check();

    expect(releases.lookups, 0);
  });

  test('tables downloaded this week are not checked', () async {
    await start(installedAt: DateTime.now());

    await check();

    expect(releases.lookups, 0);
  });

  test('nothing is asked over a mobile network', () async {
    await start(transport: NetworkTransport.cellular);

    await check();

    expect(releases.lookups, 0);
  });

  test('nor over a Wi-Fi the system counts as metered', () async {
    await start(metered: true);

    await check();

    expect(releases.lookups, 0);
  });

  test('the release already installed is not downloaded again', () async {
    await start(tags: (geoip: _installedRelease, geosite: _installedRelease));

    await check();

    expect(releases.downloads, isEmpty);
    expect(background().checkedAt, isNotNull);
    expect(background().installedAt, isNull);
  });

  test('a newer release is installed under the tags it was found by', () async {
    await start();

    await check();

    expect(releases.downloads, [newer]);
    final manifest = await onDisk();
    expect(manifest?.geoipRelease, newer.geoip);
    expect(manifest?.geositeRelease, newer.geosite);
    expect(background().installedAt, isNotNull);
    expect(background().failure, isNull);
  });

  test(
    'a download that did not arrive keeps the set and is tried again',
    () async {
      await start(
        failure: const GeoTablesFailure(GeoTablesFailureReason.unreachable),
      );
      final before = await onDisk();

      await check();

      expect((await onDisk())?.geoipDigest, before?.geoipDigest);
      expect(background().failure, GeoTablesFailureReason.unreachable);
      expect(background().checkedAt, isNull);
      expect(container.read(geoTablesControllerProvider).failure, isNull);
    },
  );

  test('a set refused for what it holds waits for the next week', () async {
    await start(
      failure: const GeoTablesFailure(GeoTablesFailureReason.setsMissing),
    );

    await check();

    expect(background().failure, GeoTablesFailureReason.setsMissing);
    expect(background().checkedAt, isNotNull);
    expect((await onDisk())?.geoipRelease, _installedRelease);
  });
}
