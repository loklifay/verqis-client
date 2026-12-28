import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/traffic/split_driver_status.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/rule_group.dart';
import 'package:verqis_client/domain/traffic/session_policy.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/split_driver_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/traffic/fake_browser_catalog.dart';
import '../../data/traffic/fake_split_driver.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late ProviderContainer container;
  late FakeTunnelChannel channel;
  late AppLocalizations l10n;
  late _HeldSaves policies;
  late FakeBrowserCatalog browsers;
  late StreamController<String> packageChanges;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    policies = _HeldSaves();
    browsers = FakeBrowserCatalog(
      apps: const ['org.mozilla.firefox', 'com.android.chrome'],
    );
    packageChanges = StreamController<String>.broadcast();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(trafficPolicy: policies).overrides,
        onDesktopHostProvider.overrideWithValue(false),
        browserCatalogProvider.overrideWithValue(browsers),
        packageChangesProvider.overrideWith(
          (ref) => packageChanges.stream.map(PackageChange.new),
        ),
        installedAppsProvider.overrideWith(
          (ref) async => const [
            InstalledApp(
              packageName: 'org.mozilla.firefox',
              name: 'Firefox',
              hasIcon: false,
              isLaunchable: true,
              isSystem: false,
            ),
            InstalledApp(
              packageName: 'org.example.notes',
              name: 'Notes',
              hasIcon: false,
              isLaunchable: true,
              isSystem: false,
            ),
            InstalledApp(
              packageName: 'org.example.maps',
              name: 'Maps',
              hasIcon: false,
              isLaunchable: true,
              isSystem: false,
            ),
            InstalledApp(
              packageName: 'com.android.chrome',
              name: 'Chrome',
              hasIcon: false,
              isLaunchable: true,
              isSystem: false,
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

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setAppPackages(const [
          'org.mozilla.firefox',
          'org.telegram.messenger',
        ]);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.appSplitTunneling);
    await tester.pumpAndSettle();
  }

  List<String> chosen() =>
      container.read(trafficPolicyControllerProvider).value!.appPackages;

  Future<void> tickAllShown(WidgetTester tester) async {
    await tester.tap(find.byTooltip(l10n.splitFilters));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.appSplitTickAll));
    await tester.pumpAndSettle();
  }

  testWidgets('a browser leaves the tunnel at once, said with the way back', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.text('Chrome'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l10n.appSplitBrowserTitle), findsOneWidget);
    expect(find.text(l10n.appSplitBrowserMessage('Chrome')), findsOneWidget);
    expect(chosen(), [
      'org.mozilla.firefox',
      'org.telegram.messenger',
      'com.android.chrome',
    ]);

    await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(chosen(), ['org.mozilla.firefox', 'org.telegram.messenger']);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Firefox'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.appSplitBrowserTitle), findsNothing);
    expect(chosen(), ['org.telegram.messenger']);
  });

  testWidgets('in an including list it is unticking a browser that is said', (
    tester,
  ) async {
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setAppsMode(AppsMode.onlyListed);
    await open(tester);

    await tester.tap(find.text('Chrome'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.appSplitBrowserTitle), findsNothing);

    await tester.tap(find.text('Firefox'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l10n.appSplitBrowserMessage('Firefox')), findsOneWidget);
    expect(chosen(), ['org.telegram.messenger', 'com.android.chrome']);
    await tester.pumpAndSettle();
  });

  testWidgets('a browser installed over the open form is left out as well', (
    tester,
  ) async {
    await open(tester);
    final answering = Completer<void>();
    browsers
      ..apps = const [
        'org.mozilla.firefox',
        'com.android.chrome',
        'org.example.maps',
      ]
      ..heldBy = answering.future;
    packageChanges.add('org.example.maps');
    await tester.pumpAndSettle();

    await tickAllShown(tester);
    expect(find.text(l10n.appSplitTickAllBrowsersTitle), findsNothing);
    answering.complete();
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(AppButton, l10n.appSplitTickAllButBrowsers),
    );
    await tester.pumpAndSettle();

    expect(chosen(), [
      'org.mozilla.firefox',
      'org.telegram.messenger',
      'org.example.notes',
    ]);
  });

  testWidgets('browsers the system would not name are asked for again', (
    tester,
  ) async {
    browsers.apps = null;
    await open(tester);

    await tickAllShown(tester);
    expect(find.text(l10n.appSplitTickAllBrowsersUnknown), findsOneWidget);
    expect(chosen(), ['org.mozilla.firefox', 'org.telegram.messenger']);
    browsers.apps = const ['org.mozilla.firefox', 'com.android.chrome'];
    await tester.tap(find.widgetWithText(AppButton, l10n.commonRetry));
    await tester.pumpAndSettle();

    expect(find.text(l10n.appSplitTickAllBrowsersTitle), findsOneWidget);
    await tester.tap(
      find.widgetWithText(AppButton, l10n.appSplitTickAllButBrowsers),
    );
    await tester.pumpAndSettle();
    expect(chosen(), isNot(contains('com.android.chrome')));
  });

  testWidgets('ticking all that is shown can leave the browsers out', (
    tester,
  ) async {
    await open(tester);

    await tickAllShown(tester);
    expect(find.text(l10n.appSplitTickAllBrowsersTitle), findsOneWidget);
    await tester.tap(
      find.widgetWithText(AppButton, l10n.appSplitTickAllButBrowsers),
    );
    await tester.pumpAndSettle();

    expect(chosen(), [
      'org.mozilla.firefox',
      'org.telegram.messenger',
      'org.example.maps',
      'org.example.notes',
    ]);
  });

  testWidgets('ticking all that is shown takes the browsers when told to', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), 'chrome');
    await tester.pumpAndSettle();

    await tickAllShown(tester);
    await tester.tap(find.widgetWithText(AppButton, l10n.appSplitTickAllEvery));
    await tester.pumpAndSettle();

    expect(chosen(), [
      'org.mozilla.firefox',
      'org.telegram.messenger',
      'com.android.chrome',
    ]);
  });

  testWidgets('an including list ticks all that is shown without asking', (
    tester,
  ) async {
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setAppsMode(AppsMode.onlyListed);
    await open(tester);

    await tickAllShown(tester);

    expect(find.text(l10n.appSplitTickAllBrowsersTitle), findsNothing);
    expect(chosen(), [
      'org.mozilla.firefox',
      'org.telegram.messenger',
      'com.android.chrome',
      'org.example.maps',
      'org.example.notes',
    ]);
  });

  // An update takes the package away for a moment.
  testWidgets('a chosen application not installed now is said and kept', (
    tester,
  ) async {
    await open(tester);

    expect(find.text(l10n.appSplitMissingApps(1)), findsOneWidget);
    expect(chosen(), ['org.mozilla.firefox', 'org.telegram.messenger']);
  });

  testWidgets('it leaves the list only when asked', (tester) async {
    await open(tester);

    await tester.tap(
      find.widgetWithText(AppButton, l10n.appSplitMissingRemove),
    );
    await tester.pumpAndSettle();

    expect(chosen(), ['org.mozilla.firefox']);
    expect(find.text(l10n.appSplitMissingApps(1)), findsNothing);
  });

  testWidgets('an application the interface was built without is said '
      'while the session is up', (tester) async {
    await open(tester);

    channel.emitStatus(ConnectionStatus.connected, appsBehind: true);
    await tester.pumpAndSettle();

    expect(find.text(l10n.appSplitAppsBehind), findsOneWidget);

    channel.emitStatus(ConnectionStatus.disconnected, appsBehind: true);
    await tester.pumpAndSettle();

    expect(find.text(l10n.appSplitAppsBehind), findsNothing);
  });

  testWidgets('ticks made before the previous one was saved all stay', (
    tester,
  ) async {
    await open(tester);
    policies.holding = true;

    await tester.tap(find.text('Notes'));
    await tester.pump();
    await tester.tap(find.text('Maps'));
    await tester.pump();
    await tester.tap(find.text('Firefox'));
    await tester.pump();
    policies.holding = false;
    for (var turn = 0; turn < 5; turn++) {
      policies.release();
      await tester.pump();
    }

    expect(chosen(), [
      'org.telegram.messenger',
      'org.example.notes',
      'org.example.maps',
    ]);
    container.invalidate(trafficPolicyControllerProvider);
    await container.read(trafficPolicyControllerProvider.future);
    expect(chosen(), [
      'org.telegram.messenger',
      'org.example.notes',
      'org.example.maps',
    ]);
  });

  group('a folder on the desktop', () {
    late FakeSplitDriver driver;
    late FakeFileExchange files;

    /// Its own container: the one above stands for a phone.
    Future<ProviderContainer> openDesktop(
      WidgetTester tester, {
      List<String> paths = const <String>[],
      SettingsProfiles profiles = SettingsProfiles.empty,
    }) async {
      driver = FakeSplitDriver(installed: true);
      files = FakeFileExchange();
      final preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      final desktop = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          ...TestService(channel: channel).overrides,
          ...TestStores(
            settingsProfiles: InMemorySecureStore(
              entries: storedProfilesDocument(profiles),
            ),
          ).overrides,
          onDesktopHostProvider.overrideWithValue(true),
          splitDriverProvider.overrideWithValue(driver),
          fileExchangeProvider.overrideWithValue(files),
        ],
      );
      addTearDown(desktop.dispose);
      await desktop
          .read(profilesEnabledControllerProvider.notifier)
          .set(enabled: profiles.profiles.isNotEmpty);
      await desktop.read(trafficPolicyControllerProvider.future);
      await desktop
          .read(trafficPolicyControllerProvider.notifier)
          .editAppPaths((_) => paths);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: desktop, child: const VerqisApp()),
      );
      await tester.pumpAndSettle();
      desktop.read(routerProvider).go(AppRoutes.appSplitTunneling);
      await tester.pumpAndSettle();
      return desktop;
    }

    Future<void> addFolder(WidgetTester tester) async {
      await tester.tap(find.byTooltip(l10n.commonAdd));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.appSplitAddFolder));
      // Not settled: that would run the toast out.
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    testWidgets('says how many programs the service found in it', (
      tester,
    ) async {
      final desktop = await openDesktop(tester, paths: [r'C:\Games\']);
      driver.folders = const [SplitFolder(path: r'C:\Games\', programs: 12)];
      desktop.invalidate(splitDriverControllerProvider);
      await tester.pumpAndSettle();

      expect(find.text('Games'), findsOneWidget);
      expect(find.text(l10n.appSplitFolderPrograms(12)), findsOneWidget);
    });

    testWidgets('one the limit cut says so with the limit', (tester) async {
      final desktop = await openDesktop(tester, paths: [r'C:\Games\']);
      driver
        ..folders = const [
          SplitFolder(path: r'C:\Games\', programs: 2000, truncated: true),
        ]
        ..programLimit = 2048;
      desktop.invalidate(splitDriverControllerProvider);
      await tester.pumpAndSettle();

      expect(find.text(l10n.appSplitFolderTruncated(2048)), findsOneWidget);
    });

    testWidgets('one picked from the «+» goes in marked as a folder', (
      tester,
    ) async {
      final desktop = await openDesktop(tester);
      files.pickedFolder = r'C:\Apps\Discord';

      await addFolder(tester);

      expect(desktop.read(trafficPolicyControllerProvider).value!.appPaths, [
        r'C:\Apps\Discord\',
      ]);
      expect(
        desktop.read(toastQueueProvider).visible.map((toast) => toast.title),
        contains(l10n.appSplitFolderAdded),
      );
    });

    testWidgets('one picked out for the profiles joins no list', (
      tester,
    ) async {
      final desktop = await openDesktop(
        tester,
        paths: [r'C:\Apps\mail.exe'],
        profiles: const SettingsProfiles(
          profiles: [
            SettingsProfile(id: 'work', name: 'Work', apps: SessionApps()),
          ],
        ),
      );
      files.pickedFolder = r'C:\Games';
      await tester.tap(find.byTooltip(l10n.appGroupSelect));
      await tester.pumpAndSettle();

      await addFolder(tester);

      expect(find.text(l10n.appGroupSelectedCount(1)), findsOneWidget);
      expect(find.text(l10n.appSplitUnlisted), findsOneWidget);
      expect(find.text(l10n.appSplitFolderAdded), findsNothing);
      expect(desktop.read(trafficPolicyControllerProvider).value!.appPaths, [
        r'C:\Apps\mail.exe',
      ]);

      await tester.tap(find.text('Games'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.appGroupSelectedCount(0)), findsOneWidget);
      expect(find.text('Games'), findsOneWidget);

      files.pickedFolder = r'c:\games';
      await addFolder(tester);
      expect(find.text(l10n.appGroupSelectedCount(1)), findsOneWidget);
      expect(find.text(l10n.appSplitUnlisted), findsOneWidget);
    });

    testWidgets('one already in the list is not put in twice', (tester) async {
      final desktop = await openDesktop(tester, paths: [r'C:\Apps\Discord\']);
      files.pickedFolder = r'C:\Apps\Discord';

      await addFolder(tester);

      expect(desktop.read(trafficPolicyControllerProvider).value!.appPaths, [
        r'C:\Apps\Discord\',
      ]);
      expect(
        desktop.read(toastQueueProvider).visible.map((toast) => toast.title),
        contains(l10n.appSplitFolderExists),
      );
    });
  });
}

/// A policy store whose saves wait, while [holding], until [release].
final class _HeldSaves implements SecureStore {
  final InMemorySecureStore stored = InMemorySecureStore();
  final List<Completer<void>> _held = <Completer<void>>[];
  bool holding = false;

  void release() {
    for (final held in _held) {
      if (!held.isCompleted) held.complete();
    }
  }

  @override
  Future<Result<Map<String, Object?>>> load() => stored.load();

  @override
  Future<Result<void>> save(Map<String, Object?> entries) async {
    if (holding) {
      final held = Completer<void>();
      _held.add(held);
      await held.future;
    }
    return stored.save(entries);
  }

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) => stored.update(change);
}
