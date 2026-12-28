import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/data/desktop/service_registration.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
  });

  tearDown(() async => channel.dispose());

  /// Built in the test body: a container made outside it hangs a widget test.
  Future<ProviderContainer> start(
    WidgetTester tester, {
    required KillSwitchMode mode,
    ServiceStatus service = ServiceStatus.ready,
    ServiceRegistered? registered = const ServiceRegistered(),
    FakeService? fake,
  }) async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(
          channel: channel,
          status: service,
          service: fake,
        ).overrides,
        ...TestStores().overrides,
        onDesktopHostProvider.overrideWithValue(true),
        serviceRegistrationProbeProvider.overrideWithValue(
          () async => registered,
        ),
      ],
    );
    await container.read(trafficPolicyControllerProvider.future);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setKillSwitch(mode);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.dns);
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> report(
    WidgetTester tester,
    KillSwitchState state, {
    bool lifted = false,
    int programs = 0,
    Duration? trialLeft,
  }) async {
    channel.emitStatus(
      ConnectionStatus.disconnected,
      killSwitch: state,
      killSwitchLifted: lifted,
      killSwitchPrograms: programs,
      killSwitchTrialLeft: trialLeft,
    );
    await tester.pumpAndSettle();
  }

  group('the kill switch banner', () {
    testWidgets('a strict mode whose filters did not go in claims no block', (
      tester,
    ) async {
      final container = await start(tester, mode: KillSwitchMode.strict);

      await report(tester, KillSwitchState.failed);

      expect(find.text(l10n.killSwitchBlocksNetworkTitle), findsNothing);
      container.dispose();
    });

    testWidgets('a network opened for now claims no block', (tester) async {
      final container = await start(tester, mode: KillSwitchMode.strict);

      await report(tester, KillSwitchState.off, lifted: true);

      expect(find.text(l10n.killSwitchBlocksNetworkTitle), findsNothing);
      container.dispose();
    });

    testWidgets('a block held to the chosen programs leaves this one '
        'alone', (tester) async {
      final container = await start(tester, mode: KillSwitchMode.strict);

      await report(tester, KillSwitchState.blocking, programs: 2);

      expect(find.text(l10n.killSwitchBlocksNetworkTitle), findsNothing);
      container.dispose();
    });

    testWidgets('a block the service confirms offers to turn the mode off', (
      tester,
    ) async {
      final container = await start(tester, mode: KillSwitchMode.strict);

      await report(tester, KillSwitchState.blocking);

      expect(find.text(l10n.killSwitchBlocksNetworkTitle), findsOneWidget);
      await tester.tap(find.widgetWithText(AppButton, l10n.killSwitchTurnOff));
      await tester.pumpAndSettle();
      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.off,
      );
      container.dispose();
    });

    testWidgets('a block of a trial is ended, the stored mode being off', (
      tester,
    ) async {
      final fake = FakeService();
      final container = await start(
        tester,
        mode: KillSwitchMode.off,
        fake: fake,
      );

      await report(
        tester,
        KillSwitchState.blocking,
        trialLeft: const Duration(seconds: 90),
      );
      await tester.tap(find.widgetWithText(AppButton, l10n.killSwitchTurnOff));
      await tester.pumpAndSettle();

      expect([
        for (final request in fake.requests) request['method'],
      ], contains(ServiceProtocol.methodKillSwitchTrialStop));
      container.dispose();
    });

    testWidgets('filters left with the mode off are named, not hidden', (
      tester,
    ) async {
      final container = await start(tester, mode: KillSwitchMode.off);

      await report(tester, KillSwitchState.orphaned);

      expect(find.text(l10n.sessionStateKillSwitchOrphaned), findsOneWidget);
      expect(
        find.widgetWithText(AppButton, l10n.killSwitchTurnOff),
        findsNothing,
      );
      container.dispose();
    });

    testWidgets('a service that does not answer leaves the block unknown', (
      tester,
    ) async {
      final container = await start(
        tester,
        mode: KillSwitchMode.strict,
        service: ServiceStatus.unavailable,
      );

      expect(find.text(l10n.killSwitchUnknownTitle), findsOneWidget);
      expect(find.text(l10n.killSwitchBlocksNetworkTitle), findsNothing);

      await tester.tap(
        find.widgetWithText(AppButton, l10n.killSwitchOpenSettings),
      );
      await tester.pumpAndSettle();
      expect(
        container.read(routerProvider).state.matchedLocation,
        AppRoutes.killSwitch,
      );
      container.dispose();
    });

    testWidgets('a service not installed has no filters to leave', (
      tester,
    ) async {
      final container = await start(
        tester,
        mode: KillSwitchMode.strict,
        service: ServiceStatus.unavailable,
        registered: null,
      );

      expect(find.text(l10n.killSwitchUnknownTitle), findsNothing);
      container.dispose();
    });
  });
}
