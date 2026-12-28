import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();

    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<Server> addServer({TrafficCover cover = TrafficCover.off}) async {
    final decoded = decodeServer(id: 'server-1', json: amneziaServerJson());
    final server = Server(
      id: decoded.id,
      name: decoded.name,
      hostName: decoded.hostName,
      containers: [
        for (final entry in decoded.containers)
          ContainerConfig(
            containerName: entry.containerName,
            protocolConfig: entry.protocolConfig,
            cover: cover,
          ),
      ],
      defaultContainerName: decoded.defaultContainerName,
    );
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(server);
    return server;
  }

  Future<void> openCover(WidgetTester tester, String containerName) async {
    container
        .read(routerProvider)
        .go('${AppRoutes.trafficCover}?id=server-1&container=$containerName');
    await tester.pumpAndSettle();
  }

  ContainerConfig storedContainer(String name) => container
      .read(serversControllerProvider)
      .value!
      .servers
      .single
      .tunnelContainerNamed(name)!;

  testWidgets('cover is off until somebody chooses otherwise', (tester) async {
    final server = await addServer();
    await pumpApp(tester);
    await openCover(tester, server.containers.first.containerName);

    expect(find.text(l10n.screenTrafficCover), findsWidgets);
    expect(find.text(l10n.trafficCoverHonest), findsOneWidget);
    expect(find.byType(AppTextField), findsNothing);
  });

  testWidgets('choosing a mode names the price before anything is saved', (
    tester,
  ) async {
    final server = await addServer();
    await pumpApp(tester);
    await openCover(tester, server.containers.first.containerName);

    await tester.tap(find.text(l10n.trafficCoverModeQuiet));
    await tester.pumpAndSettle();

    // The band, the cadence and the silence, and the price of all three.
    expect(find.byType(AppTextField), findsNWidgets(3));
    expect(find.textContaining('an hour'), findsOneWidget);
    expect(
      storedContainer(server.containers.first.containerName).cover.isEnabled,
      isFalse,
    );
  });

  testWidgets('a chosen profile is written to the container', (tester) async {
    final server = await addServer();
    final name = server.containers.first.containerName;
    await pumpApp(tester);
    await openCover(tester, name);

    await tester.tap(find.text(l10n.trafficCoverModeSteady));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(AppTextField).at(0), '200-900');
    await tester.enterText(find.byType(AppTextField).at(1), '300-1200');
    await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
    await tester.pumpAndSettle();

    final stored = storedContainer(name).cover;
    expect(stored.mode, CoverMode.steady);
    expect(stored.minSize, 200);
    expect(stored.maxSize, 900);
    expect(stored.minPeriod, const Duration(milliseconds: 300));
    expect(stored.maxPeriod, const Duration(milliseconds: 1200));
  });

  testWidgets('a band outside the bounds is refused rather than stored', (
    tester,
  ) async {
    final server = await addServer();
    final name = server.containers.first.containerName;
    await pumpApp(tester);
    await openCover(tester, name);

    await tester.tap(find.text(l10n.trafficCoverModeSteady));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(AppTextField).at(0), '200-4000');
    await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
    await tester.pumpAndSettle();

    expect(
      find.text(
        l10n.trafficCoverErrorSizes(minimumCoverSize, maximumCoverSize),
      ),
      findsOneWidget,
    );
    expect(storedContainer(name).cover.isEnabled, isFalse);
  });

  testWidgets('turning cover off takes the profile off the container', (
    tester,
  ) async {
    final server = await addServer(
      cover: const TrafficCover(mode: CoverMode.steady),
    );
    final name = server.containers.first.containerName;
    await pumpApp(tester);
    await openCover(tester, name);

    await tester.tap(find.text(l10n.trafficCoverModeOff));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
    await tester.pumpAndSettle();

    expect(storedContainer(name).cover, TrafficCover.off);
  });

  testWidgets('a tunnel that is down says the question cannot be asked', (
    tester,
  ) async {
    final server = await addServer();
    await pumpApp(tester);
    await openCover(tester, server.containers.first.containerName);

    expect(find.text(l10n.trafficCoverOffline), findsNothing);

    await tester.tap(find.text(l10n.trafficCoverModeQuiet));
    await tester.pumpAndSettle();

    expect(
      find.text(l10n.trafficCoverOffline),
      findsNothing,
      reason: 'the mode is only typed until it is applied',
    );

    await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
    await tester.pumpAndSettle();

    expect(find.text(l10n.trafficCoverOffline), findsOneWidget);
  });

  testWidgets('the screen is reachable from the server it belongs to', (
    tester,
  ) async {
    final server = await addServer();
    await pumpApp(tester);
    container.read(routerProvider).go('${AppRoutes.serverDetails}?id=server-1');
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.screenTrafficCover));
    await tester.pumpAndSettle();

    expect(find.text(l10n.trafficCoverHonest), findsOneWidget);
    expect(server.containers, isNotEmpty);
  });

  testWidgets('the radio group offers exactly the three modes', (tester) async {
    final server = await addServer();
    await pumpApp(tester);
    await openCover(tester, server.containers.first.containerName);

    final group = tester.widget<AppChoiceList<CoverMode>>(
      find.byType(AppChoiceList<CoverMode>),
    );
    expect(group.choices.map((choice) => choice.value), CoverMode.values);
  });

  testWidgets('the stage names the profile in force and its price', (
    tester,
  ) async {
    final server = await addServer(
      cover: const TrafficCover(mode: CoverMode.steady),
    );
    await pumpApp(tester);
    await openCover(tester, server.containers.first.containerName);

    final well = tester.widget<AppStageWell>(find.byType(AppStageWell));
    expect(well.title, l10n.trafficCoverModeSteady);
    expect(well.detail, contains('an hour'));
    expect(find.text(l10n.trafficCoverOffline), findsOneWidget);
  });
}
