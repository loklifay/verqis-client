import 'dart:async';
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
import 'package:verqis_client/core/poll.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/geo/geo_download.dart'
    show DownloadedGeoTables, GeoReleaseTags, GeoTablesDownloader;
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_service_tables.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/traffic/geo_tables_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/desktop/test_service.dart';
import '../../data/geo/geo_archive_test.dart' show zipOf;
import '../../data/geo/geo_table_format_test.dart'
    show category, country, table;
import '../../data/geo/geo_tables_test.dart' show digestOf;
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

Uint8List _categories() => table(<Uint8List>[
  category('CATEGORY-ADS-ALL', names: const <List<String>>[<String>[]]),
  category('GOOGLE', names: const <List<String>>[<String>[]]),
  category('NETFLIX', names: const <List<String>>[<String>[]]),
]);

Uint8List _countries({required int ranges}) => table(<Uint8List>[
  for (final code in defaultGeoipCountries)
    country(code.toUpperCase(), ranges: ranges),
]);

DownloadedGeoTable _written(Directory into, String name, Uint8List bytes) {
  final file = File('${into.path}${Platform.pathSeparator}$name')
    ..writeAsBytesSync(bytes);
  return (path: file.path, release: '202609050329', digest: digestOf(bytes));
}

/// A release whose countries differ from the installed one's.
final class _NewerRelease implements GeoTablesDownloader {
  /// Set, a download waits for it and does not arrive.
  Completer<void>? lost;

  @override
  Future<Result<GeoReleaseTags>> latest() async =>
      const Result<GeoReleaseTags>.success((
        geoip: '202609050329',
        geosite: '202609050329',
      ));

  @override
  Future<Result<DownloadedGeoTables>> download(
    Directory into, {
    required void Function(int received, int total) onProgress,
    GeoReleaseTags? releases,
  }) async {
    if (lost case final lost?) {
      await lost.future;
      return const Result<DownloadedGeoTables>.failure(
        GeoTablesFailure(GeoTablesFailureReason.unreachable),
      );
    }
    return Result<DownloadedGeoTables>.success((
      geoip: _written(into, 'geoip.dat', _countries(ranges: 2)),
      geosite: _written(into, 'dlc.dat.zip', zipOf('dlc.dat', _categories())),
    ));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late Directory support;
  late _NewerRelease downloader;
  late FakeService service;
  late bool onDesktop;

  /// Set, the next look at the directory waits for it.
  late Completer<void>? held;
  late Completer<void> waiting;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    downloader = _NewerRelease();
    service = FakeService();
    onDesktop = false;
    support = Directory.systemTemp.createTempSync('geo-order');
    held = null;
    waiting = Completer<void>();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final store = GeoTablesStore(() async {
      if (held case final wait?) {
        held = null;
        waiting.complete();
        await wait.future;
      }
      return support;
    });
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(
          channel: channel,
          client: ServiceClient(FakeService().connect),
          status: ServiceStatus.unavailable,
        ).overrides,
        ...TestStores(geoTables: store).overrides,
        geoTablesDownloaderProvider.overrideWithValue(downloader),
        serviceGeoTablesProvider.overrideWith(
          (ref) => onDesktop
              ? ServiceGeoTables(ServiceClient(service.connect))
              : null,
        ),
      ],
    );

    final scratch = Directory.systemTemp.createTempSync('geo-release');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final prepared = prepareGeoTables(
      geoip: _written(scratch, 'geoip.dat', _countries(ranges: 1)),
      geosite: _written(
        scratch,
        'dlc.dat.zip',
        zipOf('dlc.dat', _categories()),
      ),
      downloadedAt: DateTime.utc(2026, 9, 20),
      previous: null,
      chosen: defaultGeoipCountries.toSet(),
      named: const <String>{},
      categories: const <String>{'category-ads-all'},
    );
    await store.install((prepared as Success<PreparedGeoTables>).value);
    await container.read(installedGeoTablesProvider.future);
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
    support.deleteSync(recursive: true);
  });

  GeoTablesController controller() =>
      container.read(geoTablesControllerProvider.notifier);

  Future<void> name(String category) async => container
      .read(trafficPolicyControllerProvider.notifier)
      .addRule(
        TrafficRule(
          kind: RuleKind.geosite,
          value: category,
          direction: RuleDirection.bypass,
        ),
      );

  /// What the directory says against what it holds, read back from disk.
  Future<GeoTablesManifest> whole() async {
    final manifest = await container.read(geoTablesStoreProvider).read();
    if (manifest == null) fail('the tables are gone');
    String digestOn(GeoTableSource source) => digestOf(
      File('${support.path}/${GeoTablesStore.directoryName}/${source.stored}')
          .readAsBytesSync(),
    );
    expect(manifest.geoipDigest, digestOn(GeoTableSource.geoip));
    expect(manifest.geositeDigest, digestOn(GeoTableSource.geosite));
    return manifest;
  }

  Future<void> settled() async {
    final idle = await pollUntil(
      const Duration(seconds: 20),
      const Duration(milliseconds: 5),
      () =>
          container.read(geoTablesControllerProvider).step ==
          GeoTablesStep.idle,
    );
    if (!idle) fail('the tables never settled');
  }

  test('an update asked during a rebuild leaves one whole set', () async {
    await name('google');
    final release = held = Completer<void>();
    final rebuilt = controller().reconcile();
    await waiting.future;

    await controller().update();
    release.complete();
    await rebuilt;
    await settled();

    expect((await whole()).sets.carriesCategory('google'), isTrue);
  });

  test('a category named during a rebuild is cut in after it', () async {
    await name('google');
    final release = held = Completer<void>();
    final first = controller().reconcile();
    await waiting.future;

    await name('netflix');
    await controller().reconcile();
    release.complete();
    await first;
    // The cut asked meanwhile starts after the first one has gone idle.
    await pollUntil(
      const Duration(seconds: 20),
      const Duration(milliseconds: 5),
      () =>
          container
              .read(installedGeoTablesProvider)
              .value
              ?.sets
              .carriesCategory('netflix') ??
          false,
    );
    await settled();

    final sets = (await whole()).sets;
    expect(sets.carriesCategory('google'), isTrue);
    expect(sets.carriesCategory('netflix'), isTrue);
  });

  test('a service back during a download that failed gets the tables '
      'here', () async {
    onDesktop = true;
    final lost = downloader.lost = Completer<void>();
    final updating = controller().update();
    await pumpEventQueue();

    await controller().mirrorToService();
    lost.complete();
    expect(
      await updating,
      const GeoTablesFailure(GeoTablesFailureReason.unreachable),
    );
    final handed = await pollUntil(
      const Duration(seconds: 20),
      const Duration(milliseconds: 5),
      () => service.requests.any(
        (request) => request['method'] == ServiceProtocol.methodGeoInstall,
      ),
    );
    await settled();

    expect(handed, isTrue);
    expect(
      container.read(geoTablesControllerProvider).failure,
      const GeoTablesFailure(GeoTablesFailureReason.unreachable),
    );
  });
}
