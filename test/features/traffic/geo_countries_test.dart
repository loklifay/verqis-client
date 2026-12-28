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
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/geo/country_names.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/desktop/fake_service.dart';
import '../../data/geo/geo_archive_test.dart' show zipOf;
import '../../data/geo/geo_table_format_test.dart'
    show category, country, table;
import '../../data/geo/geo_tables_test.dart' show digestOf;
import '../../data/tunnel/fake_tunnel_channel.dart';

/// A release carrying the eight a device starts with and two more to choose.
Uint8List _countries() => table(<Uint8List>[
  for (final code in defaultGeoipCountries)
    country(code.toUpperCase(), ranges: 1),
  country('US', ranges: 5),
  country('FR', ranges: 3),
]);

/// Two categories in the release and one asked for, so the cut leaves one out.
Uint8List _categories() => table(<Uint8List>[
  category('CATEGORY-ADS-ALL', names: const <List<String>>[<String>[]]),
  category('GOOGLE', names: const <List<String>>[<String>[]]),
]);

Future<void> install(GeoTablesStore store, Directory scratch) async {
  DownloadedGeoTable write(String name, Uint8List bytes) {
    final file = File('${scratch.path}${Platform.pathSeparator}$name')
      ..writeAsBytesSync(bytes);
    return (path: file.path, release: '202609050329', digest: digestOf(bytes));
  }

  final prepared = prepareGeoTables(
    geoip: write('geoip.dat', _countries()),
    geosite: write('dlc.dat.zip', zipOf('dlc.dat', _categories())),
    downloadedAt: DateTime.utc(2026, 9, 20),
    previous: null,
    chosen: defaultGeoipCountries.toSet(),
    named: const <String>{},
    categories: const <String>{'category-ads-all'},
  );
  await store.install((prepared as Success<PreparedGeoTables>).value);
}

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late Directory support;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  /// Built in the test body: a container made in `setUp` hangs a widget test.
  Future<void> start() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    support = Directory.systemTemp.createTempSync('geo-countries');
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
        serviceGeoTablesProvider.overrideWithValue(null),
      ],
    );
  }

  tearDown(() async {
    container.dispose();
    await channel.dispose();
    support.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester) async {
    await start();
    // Real event-loop turns: the file system answers in real time.
    await tester.runAsync(() async {
      await install(container.read(geoTablesStoreProvider), support);
      await container.read(installedGeoTablesProvider.future);
      // The names are an asset read from disk, as the tables are.
      await container.read(countryNamesProvider('en').future);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.geoCountries);
    await tester.pumpAndSettle();
  }

  AppCheckboxTile tileOf(WidgetTester tester, String title) =>
      tester.widget<AppCheckboxTile>(
        find.byWidgetPredicate(
          (widget) => widget is AppCheckboxTile && widget.title == title,
        ),
      );

  testWidgets('every set of the release is offered, the kept ones ticked', (
    tester,
  ) async {
    await open(tester);

    expect(tileOf(tester, 'Russia').value, isTrue);
    expect(tileOf(tester, 'United States').value, isFalse);
    expect(find.textContaining('5 ranges'), findsOneWidget);
  });

  testWidgets('a country chosen now waits for the next download', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.text('United States'));
    await tester.pumpAndSettle();

    expect(container.read(geoCountriesProvider), contains('us'));
    expect(find.text(l10n.geoCountriesAwaited('US')), findsOneWidget);
  });

  testWidgets('the local set cannot be taken out', (tester) async {
    await open(tester);

    await tester.tap(find.text('PRIVATE'));
    await tester.pumpAndSettle();

    expect(container.read(geoCountriesProvider), contains('private'));
  });

  testWidgets('a country is found by its name, its English one or its code', (
    tester,
  ) async {
    await open(tester);

    for (final query in ['russ', 'ru']) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      expect(find.text('Russia'), findsOneWidget, reason: query);
      expect(find.text('United States'), findsNothing, reason: query);
    }
  });

  testWidgets('what is kept stands first, the rest by continent', (
    tester,
  ) async {
    await open(tester);

    final kept = tester.getTopLeft(find.text(l10n.geoCountriesChosen)).dy;
    final russia = tester.getTopLeft(find.text('Russia')).dy;
    final americas = tester.getTopLeft(find.text('Americas')).dy;
    final states = tester.getTopLeft(find.text('United States')).dy;
    expect(kept, lessThan(russia));
    expect(russia, lessThan(americas));
    expect(americas, lessThan(states));
  });

  testWidgets('the bar under the list counts what is kept and its ranges', (
    tester,
  ) async {
    await open(tester);

    // The local networks add a range but are no country.
    expect(
      find.text(l10n.geoCountriesSummary(7, l10n.geoCountriesRanges(8))),
      findsOneWidget,
    );
  });
}
