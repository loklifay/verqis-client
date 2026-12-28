import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/desktop/fake_service.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../wait_for.dart';
import 'geo_countries_test.dart' show install;

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late Directory support;

  Future<void> start() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    support = Directory.systemTemp.createTempSync('geo-rebuild');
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

  testWidgets('a category named by a new rule is cut into the file', (
    tester,
  ) async {
    await start();
    await tester.runAsync(() async {
      await install(container.read(geoTablesStoreProvider), support);
      await container.read(installedGeoTablesProvider.future);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();

    final installed = container.read(installedGeoTablesProvider).value;
    expect(installed?.sets.knowsCategory('google'), isTrue);
    expect(
      installed?.sets.carriesCategory('google'),
      isFalse,
      reason: 'nothing named it yet, so the cut left it out',
    );

    await container
        .read(trafficPolicyControllerProvider.notifier)
        .addRule(
          const TrafficRule(
            kind: RuleKind.geosite,
            value: 'google',
            direction: RuleDirection.bypass,
          ),
        );

    // The cut runs on another isolate, whose answer fake time never sees.
    await waitFor(
      tester,
      () =>
          container
              .read(installedGeoTablesProvider)
              .value
              ?.sets
              .carriesCategory('google') ??
          false,
      reason: 'the categories table to be cut again',
    );
  });
}
