import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late ProviderContainer container;
  late FakeTunnelChannel channel;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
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
        onDesktopHostProvider.overrideWithValue(false),
        installedAppsProvider.overrideWith(
          (ref) async => [
            const InstalledApp(
              packageName: 'com.example.game',
              name: 'Puzzle Game',
              hasIcon: false,
              isLaunchable: true,
              isSystem: false,
            ),
            InstalledApp(
              packageName: 'org.mozilla.firefox',
              name: 'Firefox',
              hasIcon: false,
              isLaunchable: true,
              isSystem: false,
              firstInstalled: DateTime.utc(2100),
            ),
          ],
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> open(WidgetTester tester, String route) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setAppPackages(const ['com.example.game']);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(route);
    await tester.pumpAndSettle();
  }

  TrafficPolicy policy() =>
      container.read(trafficPolicyControllerProvider).value!;

  testWidgets('ticking an app blocks it and takes it off the split list', (
    tester,
  ) async {
    await open(tester, AppRoutes.appBlock);

    expect(find.text(l10n.appBlockChosenForSplit), findsOneWidget);

    await tester.tap(find.text('Puzzle Game'));
    await tester.pumpAndSettle();

    expect(policy().blockedAppPackages, ['com.example.game']);
    expect(policy().appPackages, isEmpty);
    expect(find.text(l10n.appBlockChosenForSplit), findsNothing);
  });

  testWidgets('the menu of a blocked app keeps it off mobile data alone', (
    tester,
  ) async {
    await open(tester, AppRoutes.appBlock);
    await tester.tap(find.text('Puzzle Game'));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Puzzle Game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.appBlockOnCellular));
    await tester.pumpAndSettle();

    expect(policy().blockedAppNetworks, {
      'com.example.game': AppBlockNetwork.cellular,
    });
    expect(find.text(l10n.appBlockOnCellular), findsOneWidget);
  });

  testWidgets('an app installed after the switch went on is blocked and '
      'marked when the list is read again', (tester) async {
    await open(tester, AppRoutes.appBlock);
    await tester.tap(find.text(l10n.appBlockNewApps));
    await tester.pumpAndSettle();

    expect(policy().blockNewAppsSince, isNotNull);
    expect(policy().blockedAppPackages, isEmpty);

    container.invalidate(installedAppsProvider);
    await tester.pumpAndSettle();

    expect(policy().blockedAppPackages, ['org.mozilla.firefox']);
    expect(find.text(l10n.appBlockNewApp), findsOneWidget);

    await tester.tap(find.text('Firefox'));
    await tester.pumpAndSettle();

    expect(policy().blockedAppPackages, isEmpty);
    expect(policy().newlyBlockedApps, isEmpty);
    expect(find.text(l10n.appBlockNewApp), findsNothing);
  });

  testWidgets('the menu of a blocked app lets it through for a while and '
      'blocks it again', (tester) async {
    await open(tester, AppRoutes.appBlock);
    await tester.tap(find.text('Puzzle Game'));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Puzzle Game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.appBlockPause));
    await tester.pumpAndSettle();

    final until = policy().blockedAppPauses['com.example.game'];
    expect(
      until?.difference(DateTime.now()).inMinutes,
      inInclusiveRange(14, 15),
    );
    expect(find.textContaining(l10n.appBlockPausedUntil('')), findsOneWidget);

    await tester.longPress(find.text('Puzzle Game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.appBlockResume));
    await tester.pumpAndSettle();

    expect(policy().blockedAppPauses, isEmpty);
    expect(policy().blockedAppPackages, ['com.example.game']);
    expect(find.textContaining(l10n.appBlockPausedUntil('')), findsNothing);
  });

  testWidgets('the notices of refused apps are switched on the screen', (
    tester,
  ) async {
    await open(tester, AppRoutes.appBlock);
    await tester.tap(find.text(l10n.appBlockNotify));
    await tester.pumpAndSettle();

    expect(policy().blockedAppsNotify, isTrue);
  });

  testWidgets('a pause the service gave from its notice is kept and the '
      'service told so', (tester) async {
    await open(tester, AppRoutes.appBlock);
    await tester.tap(find.text('Puzzle Game'));
    await tester.pumpAndSettle();
    final until = DateTime.now().toUtc().add(const Duration(minutes: 15));

    channel.emitStatus(
      ConnectionStatus.disconnected,
      appsLetThrough: {'com.example.game': until, 'org.example.other': until},
    );
    await tester.pumpAndSettle();

    expect(policy().blockedAppPauses, {'com.example.game': until});
    expect(channel.forgottenLetThrough, [
      {'com.example.game': until},
    ]);
    expect(find.textContaining(l10n.appBlockPausedUntil('')), findsOneWidget);

    channel.emitStatus(
      ConnectionStatus.disconnected,
      appsLetThrough: {'org.example.other': until},
    );
    await tester.pumpAndSettle();
    expect(channel.forgottenLetThrough, hasLength(1));

    await container
        .read(trafficPolicyControllerProvider.notifier)
        .pauseBlockedApp('com.example.game', paused: false);
    await tester.pumpAndSettle();
  });

  testWidgets('the split list names an app it does not hold as blocked', (
    tester,
  ) async {
    await open(tester, AppRoutes.appSplitTunneling);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setBlockedApps(const ['com.example.game'], onDesktop: false);
    await tester.pumpAndSettle();

    expect(find.text(l10n.screenAppBlock), findsOneWidget);
    expect(policy().appPackages, isEmpty);
  });

  testWidgets('on the desktop a folder picked from the «+» is blocked as one', (
    tester,
  ) async {
    final files = FakeFileExchange()..pickedFolder = r'C:\Games';
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final desktop = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        onDesktopHostProvider.overrideWithValue(true),
        fileExchangeProvider.overrideWithValue(files),
      ],
    );
    addTearDown(desktop.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: desktop, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    desktop.read(routerProvider).go(AppRoutes.appBlock);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.commonAdd));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.appSplitAddFolder));
    await tester.pumpAndSettle();

    expect(
      desktop.read(trafficPolicyControllerProvider).value!.blockedAppPaths,
      [r'C:\Games\'],
    );
    expect(find.text('Games'), findsOneWidget);
  });
}
