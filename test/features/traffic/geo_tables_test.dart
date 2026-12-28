import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/geo/geo_download.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/format/byte_rate.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/geo/geo_archive_test.dart' show zipOf;
import '../../data/geo/geo_table_format_test.dart'
    show category, country, table;
import '../../data/geo/geo_tables_test.dart' as fixtures show digestOf;
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/desktop/fake_service.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../wait_for.dart';

Uint8List _countries() => table(<Uint8List>[
  for (final code in defaultGeoipCountries)
    country(code.toUpperCase(), ranges: 1),
]);

Uint8List _categories() => table(<Uint8List>[
  category('CATEGORY-ADS-ALL', names: const <List<String>>[<String>[]]),
]);

/// A download that lands two written files, the way the real one does.
final class FakeDownloader implements GeoTablesDownloader {
  FakeDownloader({this.failure});

  final AppFailure? failure;
  int calls = 0;

  @override
  Future<Result<GeoReleaseTags>> latest() async =>
      const Result<GeoReleaseTags>.success((
        geoip: '202609050329',
        geosite: '202609050329',
      ));

  @override
  Future<Result<DownloadedGeoTables>> download(
    Directory into, {
    required GeoDownloadProgress onProgress,
    GeoReleaseTags? releases,
  }) async {
    calls++;
    if (failure case final AppFailure failed) {
      return Result<DownloadedGeoTables>.failure(failed);
    }

    final countries = _countries();
    final categories = _categories();
    onProgress(countries.length, countries.length + categories.length);
    return Result<DownloadedGeoTables>.success((
      geoip: _write(into, 'geoip.dat', countries),
      geosite: _write(into, 'dlc.dat.zip', zipOf('dlc.dat', categories)),
    ));
  }

  DownloadedGeoTable _write(Directory into, String name, Uint8List bytes) {
    final file = File('${into.path}${Platform.pathSeparator}$name')
      ..writeAsBytesSync(bytes);
    return (
      path: file.path,
      release: '202609050329',
      digest: fixtures.digestOf(bytes),
    );
  }
}

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late Directory support;
  late FakeDownloader downloader;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> start({AppFailure? failure}) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    support = Directory.systemTemp.createTempSync('geo-sheet');
    downloader = FakeDownloader(failure: failure);
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(
          channel: channel,
          client: ServiceClient(FakeService().connect),
          status: ServiceStatus.unavailable,
        ).overrides,
        ...TestStores(geoTables: GeoTablesStore(() async => support)).overrides,
        // Without a document store `path_provider` leaves a retry timer.
        geoTablesDownloaderProvider.overrideWithValue(downloader),
        // A test has no service to open a pipe to.
        serviceGeoTablesProvider.overrideWithValue(null),
      ],
    );
  }

  tearDown(() async {
    container.dispose();
    await channel.dispose();
    support.deleteSync(recursive: true);
  });

  Future<void> openScreen(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.siteSplitTunneling);
    await tester.pumpAndSettle();
  }

  Future<void> openSheet(WidgetTester tester) async {
    await openScreen(tester);
    await tester.tap(find.byTooltip(l10n.geoTablesTitle));
    await tester.pumpAndSettle();
  }

  /// Waits for [until] in real time: the spinner never settles, and fake time
  /// never sees the isolate's answer.
  Future<void> waitShown(WidgetTester tester, Finder until) => waitFor(
    tester,
    () => until.evaluate().isNotEmpty,
    reason: '$until to appear',
  );

  /// The other half of [waitShown]: what a screen drops once it learns something.
  Future<void> waitGone(WidgetTester tester, Finder until) => waitFor(
    tester,
    () => until.evaluate().isEmpty,
    reason: '$until to leave the screen',
  );

  Finder buttonLabelled(String label) => find.byWidgetPredicate(
    (widget) => widget is AppButton && widget.label == label,
  );

  Finder downloadButton() => buttonLabelled(
    l10n.geoTablesDownload(formatByteAmount(geoDownloadEstimateBytes, l10n)),
  );

  testWidgets('a device with no tables is told so and offered the download', (
    tester,
  ) async {
    await start();
    await openSheet(tester);

    expect(find.text(l10n.geoTablesMissing), findsOneWidget);
    expect(downloadButton(), findsOneWidget);
  });

  /// The one download in this file: a second isolate in one file never arrives.
  testWidgets('a download that came through is what the sheet then shows', (
    tester,
  ) async {
    await start();
    await openSheet(tester);

    await tester.tap(downloadButton());
    await waitShown(tester, find.text(l10n.geoTablesRemove));

    expect(downloader.calls, 1);
    expect(find.text(l10n.geoTablesMissing), findsNothing);
    expect(find.textContaining('8 countries'), findsOneWidget);
    expect(
      Directory('${support.path}${Platform.pathSeparator}geo').existsSync(),
      isTrue,
    );
  });

  testWidgets('a download that did not arrive says why and leaves nothing', (
    tester,
  ) async {
    await start(
      failure: const GeoTablesFailure(GeoTablesFailureReason.unreachable),
    );
    await openSheet(tester);

    await tester.tap(downloadButton());
    await waitShown(tester, find.text(l10n.failureGeoTablesUnreachable));

    expect(find.text(l10n.geoTablesMissing), findsOneWidget);
    expect(
      Directory('${support.path}${Platform.pathSeparator}geo').existsSync(),
      isFalse,
    );
  });

  testWidgets('the background update waits for a first download', (
    tester,
  ) async {
    await start();
    await openSheet(tester);

    final tile = tester.widget<AppSwitchTile>(
      find.widgetWithText(AppSwitchTile, l10n.geoTablesBackground),
    );
    expect(tile.value, isFalse);
    expect(tile.onChanged, isNull);
  });

  testWidgets('the kinds that need the tables are not offered without them', (
    tester,
  ) async {
    await start();
    await openScreen(tester);

    await tester.tap(find.byTooltip(l10n.commonAdd));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.splitAddRule));
    await tester.pumpAndSettle();

    // Waited for: reading the directory is a real file system answer.
    await waitGone(tester, find.text(l10n.ruleKindGeoip));
    expect(find.text(l10n.ruleKindGeosite), findsNothing);
    expect(find.text(l10n.ruleKindZone), findsOneWidget);
  });
}
