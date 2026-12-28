import 'dart:async';

import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_client.dart'
    show ServiceStatus;
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/data/desktop/service_registration.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/settings/proxy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late InMemorySecureStore store;
  late SharedPreferencesWithCache preferences;

  ProviderContainer containerOn({
    required bool desktop,
    FakeService? service,
    Stream<ServiceStatus>? statuses,
  }) => ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      ...TestService(
        channel: channel,
        service: service,
        statuses: statuses,
      ).overrides,
      ...TestStores(trafficPolicy: store).overrides,
      onDesktopHostProvider.overrideWithValue(desktop),
      proxyModeSupportedProvider.overrideWithValue(true),
      serviceRegistrationProbeProvider.overrideWithValue(
        () async => const ServiceRegistered(),
      ),
    ],
  );

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    container = containerOn(desktop: true);
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.killSwitch);
    await tester.pumpAndSettle();
  }

  Future<void> serviceSays(
    WidgetTester tester,
    KillSwitchState state, {
    KillSwitchShortfall shortfall = KillSwitchShortfall.none,
  }) async {
    container.read(killSwitchStateControllerProvider.notifier).report(state);
    container
        .read(killSwitchShortfallControllerProvider.notifier)
        .report(shortfall);
    await tester.pumpAndSettle();
  }

  AppStatusTone stageTone(WidgetTester tester) =>
      tester.widget<AppStage>(find.byType(AppStage)).tone;

  Future<void> chooseStrictMode() async {
    await container.read(trafficPolicyControllerProvider.future);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setKillSwitch(KillSwitchMode.strict);
  }

  group('a trial of the strict mode', () {
    late FakeService service;
    late AppLocalizations l10n;

    setUpAll(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    void serve(FakeService one) {
      container.dispose();
      service = one;
      container = containerOn(desktop: true, service: service);
    }

    setUp(() => serve(FakeService()));

    void runs() => channel.emitStatus(
      ConnectionStatus.disconnected,
      killSwitch: KillSwitchState.blocking,
      killSwitchTrialLeft: const Duration(seconds: 90),
    );

    List<Object?> asked() => [
      for (final request in service.requests)
        if ('${request['method']}'.startsWith('killswitch.')) request['method'],
    ];

    testWidgets('is asked about and handed to the service', (tester) async {
      await pump(tester);

      await tester.tap(find.text(l10n.killSwitchTrial));
      await tester.pumpAndSettle();
      expect(find.text(l10n.killSwitchTrialMessage), findsOneWidget);
      expect(asked(), isEmpty);

      await tester.tap(find.text(l10n.killSwitchTrial).last);
      await tester.pumpAndSettle();

      expect(asked(), [ServiceProtocol.methodKillSwitchTrial]);
      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.off,
        reason: 'the stored mode is what the trial returns to',
      );
    });

    testWidgets('one the service refused says so', (tester) async {
      await pump(tester);
      await tester.tap(find.text(l10n.killSwitchTrial));
      await tester.pumpAndSettle();
      service.nextError = const ServiceError(
        ServiceErrorCode.trialRefused,
        'trial_refused',
      );

      await tester.tap(find.text(l10n.killSwitchTrial).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text(l10n.killSwitchTrialNotStarted), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('counts down over a closed network and is kept', (
      tester,
    ) async {
      await pump(tester);
      runs();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text(l10n.killSwitchTrialRunning), findsOneWidget);
      expect(find.text(l10n.killSwitchStatusStrict), findsOneWidget);
      expect(find.text(l10n.killSwitchTrial), findsNothing);

      await tester.tap(find.text(l10n.killSwitchTrialKeep));
      await tester.pump();
      await tester.pump();

      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.strict,
      );
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
      expect(find.text(l10n.killSwitchTrialRunning), findsNothing);
    });

    testWidgets('is called off ahead of its time', (tester) async {
      await pump(tester);
      runs();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text(l10n.commonUndo));
      await tester.pump();

      expect(asked(), contains(ServiceProtocol.methodKillSwitchTrialStop));
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('waits for the local network to stop going past', (
      tester,
    ) async {
      await container
          .read(localNetworkControllerProvider.notifier)
          .set(enabled: true);
      await pump(tester);

      final button = find.widgetWithText(AppButton, l10n.killSwitchTrial);
      expect(tester.widget<AppButton>(button).onPressed, isNull);
      expect(find.text(l10n.killSwitchLocalNetworkConflict), findsOneWidget);
    });

    testWidgets('is not offered by a service nobody starts again', (
      tester,
    ) async {
      serve(FakeService(killSwitchTrial: false));
      await pump(tester);

      expect(find.text(l10n.killSwitchTrial), findsNothing);
    });

    testWidgets('is not offered over a mode already chosen', (tester) async {
      await chooseStrictMode();
      await pump(tester);

      expect(find.text(l10n.killSwitchTrial), findsNothing);
    });
  });

  group('on Android', () {
    setUp(() {
      container.dispose();
      container = containerOn(desktop: false);
    });

    void systemSays({required bool? alwaysOn, required bool? lockdown}) =>
        container
            .read(systemAlwaysOnControllerProvider.notifier)
            .report(alwaysOn: alwaysOn, lockdown: lockdown);

    testWidgets('says both are unknown while no service could read them', (
      tester,
    ) async {
      await pump(tester);

      expect(find.text('Set in the system settings'), findsOneWidget);
      expect(find.text('Unknown'), findsNWidgets(2));
      expect(
        find.textContaining('only while the tunnel is up'),
        findsOneWidget,
      );
    });

    testWidgets('says traffic is blocked once both are on', (tester) async {
      await pump(tester);
      systemSays(alwaysOn: true, lockdown: true);
      await tester.pumpAndSettle();

      expect(find.text('Traffic without VPN is blocked'), findsOneWidget);
      expect(find.text('On'), findsNWidgets(2));
      expect(find.textContaining('only while the tunnel is up'), findsNothing);
    });

    testWidgets('warns when always-on blocks nothing', (tester) async {
      await pump(tester);
      systemSays(alwaysOn: true, lockdown: false);
      await tester.pumpAndSettle();

      expect(
        find.text('Connections without VPN are not blocked'),
        findsOneWidget,
      );
      expect(find.text('On'), findsOneWidget);
      expect(find.text('Off'), findsOneWidget);
    });
  });

  group('the mode', () {
    testWidgets('shows on the stage what each mode does to the network', (
      tester,
    ) async {
      await pump(tester);

      expect(find.text('Nothing is blocked'), findsOneWidget);
      expect(find.text('Network open'), findsNWidgets(2));

      await tester.tap(find.text('While connected'));
      await tester.pumpAndSettle();
      expect(
        find.text('Nothing is blocked'),
        findsOneWidget,
        reason: 'the choice is not yet what the service does',
      );
      await serviceSays(tester, KillSwitchState.waiting);

      expect(find.text('A dropped tunnel closes the network'), findsOneWidget);
      expect(
        find.text('A dropped tunnel keeps traffic out of the open network'),
        findsOneWidget,
      );
      expect(find.text('Network open'), findsOneWidget);
      expect(find.text('Network closed'), findsOneWidget);

      await tester.tap(find.text('Always'));
      await tester.pumpAndSettle();
      await serviceSays(tester, KillSwitchState.blocking);

      expect(find.text('No network without the tunnel'), findsOneWidget);
      expect(find.text('Network open'), findsNothing);
      expect(find.text('Network closed'), findsNWidgets(2));
    });

    testWidgets('the stage says what is in force, not what is chosen', (
      tester,
    ) async {
      await chooseStrictMode();
      await pump(tester);

      await serviceSays(tester, KillSwitchState.failed);
      expect(
        find.text('The kill switch is on and its filters did not go in'),
        findsNWidgets(2),
      );
      expect(find.text('Network open'), findsNWidgets(2));
      expect(stageTone(tester), AppStatusTone.warning);

      await serviceSays(
        tester,
        KillSwitchState.blocking,
        shortfall: KillSwitchShortfall.service,
      );
      expect(find.text('Network closed'), findsNWidgets(2));
      expect(stageTone(tester), AppStatusTone.warning);

      await serviceSays(tester, KillSwitchState.blocking);
      expect(stageTone(tester), AppStatusTone.good);

      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitch(KillSwitchMode.off);
      await serviceSays(tester, KillSwitchState.orphaned);
      expect(find.text('Network closed'), findsNWidgets(2));
      expect(stageTone(tester), AppStatusTone.warning);
    });

    testWidgets('a lost service leaves it unconfirmed until it is back', (
      tester,
    ) async {
      final statuses = StreamController<ServiceStatus>();
      addTearDown(() => unawaited(statuses.close()));
      container.dispose();
      container = containerOn(desktop: true, statuses: statuses.stream);
      await chooseStrictMode();
      statuses.add(ServiceStatus.ready);
      await pump(tester);
      await serviceSays(tester, KillSwitchState.blocking);
      expect(find.text('Network closed'), findsNWidgets(2));

      statuses.add(ServiceStatus.unavailable);
      await tester.pumpAndSettle();
      expect(find.text('Not confirmed'), findsNWidgets(2));
      expect(find.text('Network closed'), findsNothing);
      expect(
        find.text('Whether the kill switch is blocking is unknown'),
        findsNWidgets(2),
      );

      statuses.add(ServiceStatus.ready);
      await tester.pumpAndSettle();
      expect(find.text('Network closed'), findsNWidgets(2));
    });

    testWidgets('the strict one is taken at once and undone from its toast', (
      tester,
    ) async {
      await container.read(trafficPolicyControllerProvider.future);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitch(KillSwitchMode.soft);
      await pump(tester);

      await tester.tap(find.text('Always'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.widgetWithText(AppButton, 'Apply'), findsNothing);
      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.strict,
      );
      expect(find.text('No network until the tunnel is up'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pumpAndSettle();

      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.soft,
      );
    });
  });

  group('DNS exceptions', () {
    Future<void> type(WidgetTester tester, String address) async {
      await tester.enterText(find.byType(AppTextField), address);
      await tester.pump();
    }

    Future<void> add(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pump();
    }

    String typed(WidgetTester tester) =>
        tester.widget<AppTextField>(find.byType(AppTextField)).controller!.text;

    List<String>? allowed() => container
        .read(trafficPolicyControllerProvider)
        .value
        ?.allowedDnsServers;

    testWidgets('one being stored stays typed until it is', (tester) async {
      await chooseStrictMode();
      await pump(tester);
      final storing = Completer<void>();
      store.writesHeldBy = storing.future;

      await type(tester, '9.9.9.9');
      await add(tester);
      await add(tester);
      expect(typed(tester), '9.9.9.9');
      storing.complete();
      await tester.pumpAndSettle();

      expect(allowed(), ['9.9.9.9']);
      expect(typed(tester), isEmpty);
      expect(find.text('This resolver is already in the list.'), findsNothing);
    });

    testWidgets('the next one typed meanwhile is kept', (tester) async {
      await chooseStrictMode();
      await pump(tester);
      final storing = Completer<void>();
      store.writesHeldBy = storing.future;

      await type(tester, '9.9.9.9');
      await add(tester);
      await type(tester, '1.1.1.1');
      storing.complete();
      await tester.pumpAndSettle();

      expect(allowed(), ['9.9.9.9']);
      expect(typed(tester), '1.1.1.1');
    });

    testWidgets('one the store refused stays typed', (tester) async {
      await chooseStrictMode();
      await pump(tester);
      store.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      await type(tester, '9.9.9.9');
      await add(tester);
      await tester.pumpAndSettle();

      expect(allowed(), isEmpty);
      expect(typed(tester), '9.9.9.9');
    });

    testWidgets('a removed one comes back to its place from the toast', (
      tester,
    ) async {
      await container.read(trafficPolicyControllerProvider.future);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .editAllowedDnsServers((_) => ['1.1.1.1', '9.9.9.9', '8.8.8.8']);
      await pump(tester);

      await tester.ensureVisible(find.text('9.9.9.9'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(AppListTile, '9.9.9.9'),
          matching: find.byType(AppGlyphButton),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(container.read(activeTrafficPolicyProvider).allowedDnsServers, [
        '1.1.1.1',
        '8.8.8.8',
      ]);
      expect(find.text('9.9.9.9 removed from the exceptions'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pumpAndSettle();

      expect(container.read(activeTrafficPolicyProvider).allowedDnsServers, [
        '1.1.1.1',
        '9.9.9.9',
        '8.8.8.8',
      ]);
    });
  });

  group('running out of ways in', () {
    testWidgets('is asked about only under the strict mode', (tester) async {
      await pump(tester);

      expect(find.text('The network when no way in worked?'), findsNothing);
    });

    testWidgets('opens the network until told otherwise', (tester) async {
      await chooseStrictMode();
      await pump(tester);

      expect(find.text('The network when no way in worked?'), findsOneWidget);

      await tester.ensureVisible(find.text('Closed').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Closed').last);
      await tester.pumpAndSettle();

      expect(
        container.read(activeTrafficPolicyProvider).exhaustionOpensNetwork,
        isFalse,
      );
      // The pause is a question of its own and is left as it was.
      expect(
        container.read(activeTrafficPolicyProvider).pauseOpensNetwork,
        isNull,
      );
    });

    testWidgets('is left as it was when the pause is answered', (tester) async {
      await chooseStrictMode();
      await pump(tester);

      await tester.ensureVisible(find.text('Closed').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Closed').first);
      await tester.pumpAndSettle();

      final policy = container.read(activeTrafficPolicyProvider);
      expect(policy.pauseOpensNetwork, isFalse);
      expect(policy.exhaustionOpensNetwork, isTrue);
    });

    testWidgets('a refused answer stays as it was and says so', (tester) async {
      await chooseStrictMode();
      await pump(tester);
      store.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      await tester.ensureVisible(find.text('Closed').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Closed').last);
      await tester.pump();
      await tester.pump();

      expect(find.text('The changes could not be saved.'), findsOneWidget);
      expect(
        container.read(activeTrafficPolicyProvider).exhaustionOpensNetwork,
        isTrue,
      );
      await tester.pumpAndSettle();
    });
  });

  group('what gets past the block', () {
    testWidgets('is named only under the strict mode', (tester) async {
      await pump(tester);

      expect(find.text('What gets past the block'), findsNothing);
    });

    testWidgets('is named once the strict mode is chosen', (tester) async {
      await chooseStrictMode();
      await pump(tester);

      expect(find.text('What gets past the block'), findsOneWidget);
    });
  });

  group('invisibility on the local network', () {
    testWidgets('is off until switched on and stays apart from the mode', (
      tester,
    ) async {
      await pump(tester);

      await tester.ensureVisible(find.text('Invisible on the local network'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invisible on the local network'));
      await tester.pumpAndSettle();

      final policy = container.read(activeTrafficPolicyProvider);
      expect(policy.invisibleOnLan, isTrue);
      expect(policy.killSwitch, KillSwitchMode.off);
    });
  });

  group('the strict mode over the local network bypass', () {
    testWidgets('the store refused gives the bypass back and says so', (
      tester,
    ) async {
      await container
          .read(localNetworkControllerProvider.notifier)
          .set(enabled: true);
      await pump(tester);
      store.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      await tester.tap(find.text('Always'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pump();
      await tester.pump();

      expect(find.text('The changes could not be saved.'), findsOneWidget);
      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.off,
      );
      expect(container.read(localNetworkControllerProvider), isTrue);
      await tester.pumpAndSettle();
    });
  });

  group('the proxy mode', () {
    Future<void> proxy() async {
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
    }

    testWidgets('leaves a mode already on to be turned off here', (
      tester,
    ) async {
      await chooseStrictMode();
      await proxy();
      await pump(tester);

      expect(
        find.text(
          'Kill switch does not work in proxy mode: there is no tunnel. To '
          "block the machine's traffic, turn proxy mode off.",
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Off'));
      await tester.pumpAndSettle();

      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.off,
      );
      expect(
        container.read(activeProxyProfileProvider).mode,
        ProxyMode.loopback,
      );
    });

    testWidgets('a mode refused is left as it was', (tester) async {
      await proxy();
      await pump(tester);

      await tester.tap(find.text('While connected'));
      await tester.pumpAndSettle();
      expect(find.text('Turn off proxy mode?'), findsOneWidget);
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.off,
      );
      expect(
        container.read(activeProxyProfileProvider).mode,
        ProxyMode.loopback,
      );
    });

    testWidgets('a mode taken turns the proxy mode off first', (tester) async {
      await proxy();
      await pump(tester);

      await tester.tap(find.text('While connected'));
      await tester.pumpAndSettle();
      await tester.holdToConfirm(find.byType(AppHoldButton));
      await tester.pumpAndSettle();

      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.soft,
      );
      expect(container.read(activeProxyProfileProvider).mode, ProxyMode.off);
    });

    testWidgets('a mode the store refused gives the proxy mode back', (
      tester,
    ) async {
      await proxy();
      await pump(tester);
      store.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      await tester.tap(find.text('While connected'));
      await tester.pumpAndSettle();
      await tester.holdToConfirm(find.byType(AppHoldButton));
      await tester.pump();
      await tester.pump();

      expect(find.text('The changes could not be saved.'), findsOneWidget);
      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.off,
      );
      expect(
        container.read(activeProxyProfileProvider).mode,
        ProxyMode.loopback,
      );
      await tester.pumpAndSettle();
    });
  });
}
