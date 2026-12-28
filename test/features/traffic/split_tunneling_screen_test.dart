import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/traffic/split_driver_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/traffic/fake_split_driver.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late FakeSplitDriver driver;

  Future<void> start({required bool onDesktop}) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    driver = FakeSplitDriver();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        onDesktopHostProvider.overrideWithValue(onDesktop),
        splitDriverProvider.overrideWithValue(driver),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await channel.dispose();
    });
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.splitTunneling);
    await tester.pumpAndSettle();
  }

  group('WebRTC through the tunnel', () {
    testWidgets('is on by default and switched off by a tap', (tester) async {
      await start(onDesktop: false);
      await pump(tester);
      expect(find.text('WebRTC through the tunnel'), findsNothing);

      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();

      expect(find.text('WebRTC through the tunnel'), findsOneWidget);
      expect(container.read(activeTrafficPolicyProvider).stunInTunnel, isTrue);

      await tester.ensureVisible(find.text('WebRTC through the tunnel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('WebRTC through the tunnel'));
      await tester.pumpAndSettle();

      expect(container.read(activeTrafficPolicyProvider).stunInTunnel, isFalse);
    });

    testWidgets('is not offered on the desktop', (tester) async {
      await start(onDesktop: true);
      await pump(tester);
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();

      expect(find.text('WebRTC through the tunnel'), findsNothing);
    });
  });

  group('stalled sites through the tunnel', () {
    testWidgets('the switch is off until asked for', (tester) async {
      await start(onDesktop: false);
      await pump(tester);
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      expect(
        container.read(activeTrafficPolicyProvider).stalledToTunnel,
        isFalse,
      );

      await tester.ensureVisible(find.text('Stalled sites through the tunnel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stalled sites through the tunnel'));
      await tester.pumpAndSettle();

      expect(
        container.read(activeTrafficPolicyProvider).stalledToTunnel,
        isTrue,
      );
    });

    testWidgets('is not offered on the desktop', (tester) async {
      await start(onDesktop: true);
      await pump(tester);
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();

      expect(find.text('Stalled sites through the tunnel'), findsNothing);
    });
  });

  group('the stage', () {
    testWidgets('its switch turns the rules on and says where the rest goes', (
      tester,
    ) async {
      await start(onDesktop: false);
      await pump(tester);
      expect(find.text('Site rules are off'), findsOneWidget);

      await tester.tap(find.text('Site rules are off'));
      await tester.pumpAndSettle();

      expect(container.read(activeTrafficPolicyProvider).rulesEnabled, isTrue);
      expect(
        find.text('Rules act, the rest goes through the tunnel'),
        findsOneWidget,
      );

      await tester.tap(find.text('Past the tunnel'));
      await tester.pumpAndSettle();

      expect(
        find.text('Rules act, the rest goes past the tunnel'),
        findsOneWidget,
      );
    });

    testWidgets('the lists stay open with the switch off', (tester) async {
      await start(onDesktop: false);
      await pump(tester);

      expect(container.read(activeTrafficPolicyProvider).rulesEnabled, isFalse);
      expect(find.text('Sites'), findsOneWidget);
      expect(find.text('Applications'), findsOneWidget);
      expect(find.text('No network'), findsOneWidget);
    });
  });

  group('the scheme', () {
    testWidgets('a tap on a way turns the rest of the traffic to it', (
      tester,
    ) async {
      await start(onDesktop: false);
      await pump(tester);

      await tester.tap(find.text('Past the tunnel'));
      await tester.pumpAndSettle();

      expect(
        container.read(activeTrafficPolicyProvider).defaultDirection,
        RuleDirection.bypass,
      );
    });

    testWidgets('a rest past the tunnel with no rule into it offers the fix', (
      tester,
    ) async {
      await start(onDesktop: false);
      await pump(tester);
      await tester.tap(find.text('Site rules are off'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Past the tunnel'));
      await tester.pumpAndSettle();

      expect(find.text('Nothing enters the tunnel'), findsOneWidget);

      await tester.tap(find.text('Send everything else through the tunnel'));
      await tester.pumpAndSettle();

      expect(
        container.read(activeTrafficPolicyProvider).defaultDirection,
        RuleDirection.tunnel,
      );
      expect(find.text('Nothing enters the tunnel'), findsNothing);
    });

    testWidgets('the ways of a row stand as tall as the tallest of them', (
      tester,
    ) async {
      await start(onDesktop: false);
      await pump(tester);
      // Below the scale and above the width at which the row stacks.
      tester.view.physicalSize = const Size(400, 2400);
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();

      Finder well(String title) => find.ancestor(
        of: find.text(title),
        matching: find.byType(AppStageWell),
      );
      expect(
        tester.getTopLeft(well('Sites')).dy,
        tester.getTopLeft(well('Applications')).dy,
        reason: 'side by side, not stacked',
      );
      double heightOf(String title) => tester.getSize(well(title)).height;

      expect(heightOf('Sites'), heightOf('Applications'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a cramped direction turns from tiles into rows', (
      tester,
    ) async {
      await start(onDesktop: false);
      await pump(tester);
      expect(find.byType(AppChoiceList<RuleDirection>), findsNothing);

      tester.view.physicalSize = const Size(320, 2400);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();

      expect(find.byType(AppChoiceList<RuleDirection>), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a list no driver carries out is not said to act', (
      tester,
    ) async {
      await start(onDesktop: true);
      final policy = container.read(trafficPolicyControllerProvider.notifier);
      await policy.setAppPaths([r'C:\Apps\bank.exe']);
      await policy.setAppsEnabled(enabled: true);
      await policy.setAppsMode(AppsMode.allExceptListed);
      await pump(tester);
      expect(find.text('Driver not installed'), findsOneWidget);
      expect(find.text('1 bypassing'), findsNothing);

      driver.installed = true;
      container.invalidate(splitDriverControllerProvider);
      await tester.pumpAndSettle();
      expect(find.text('1 bypassing'), findsOneWidget);
    });

    testWidgets('the blocked applications open their screen', (tester) async {
      await start(onDesktop: false);
      await pump(tester);

      await tester.ensureVisible(find.text('No network'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No network'));
      // The list of applications keeps a progress indicator spinning.
      await tester.pump();

      expect(container.read(routerProvider).state.uri.path, AppRoutes.appBlock);
    });

    testWidgets('a list on its own way opens its screen', (tester) async {
      await start(onDesktop: false);
      await pump(tester);

      await tester.tap(find.text('Sites'));
      await tester.pumpAndSettle();

      expect(
        container.read(routerProvider).state.uri.path,
        AppRoutes.siteSplitTunneling,
      );
    });
  });
}
