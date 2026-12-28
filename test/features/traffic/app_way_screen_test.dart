import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/app_way_screen.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/traffic/fake_browser_catalog.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

InstalledApp _app(String name, {int? uid}) => InstalledApp(
  packageName: name.toLowerCase(),
  name: name,
  hasIcon: false,
  isLaunchable: true,
  isSystem: false,
  uid: uid,
);

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late InMemorySecureStore policyStore;
  late InMemorySecureStore profileStore;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;

  const only = SettingsProfile(
    id: 'only',
    name: 'Work',
    apps: SessionApps(
      appsEnabled: true,
      appsMode: AppsMode.onlyListed,
      appPackages: ['mail'],
    ),
  );
  const except = SettingsProfile(
    id: 'except',
    name: 'Office',
    apps: SessionApps(appsEnabled: true, appPackages: ['chat', 'music']),
  );
  const inherits = SettingsProfile(id: 'inherits', name: 'Home');

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    policyStore = InMemorySecureStore(
      entries: <String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            appsEnabled: true,
            appPackages: const ['mail', 'chat', 'game'],
            blockedAppPackages: const ['bank'],
            appGroups: const [AppGroup(id: 'g', name: 'Fun', enabled: false)],
            appGroupOf: const {'game': 'g'},
          ),
        ),
      },
    );
    profileStore = InMemorySecureStore(
      entries: storedProfilesDocument(
        const SettingsProfiles(profiles: [only, inherits, except]),
      ),
    );
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setBool(profilesEnabledKey, true);
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(
          trafficPolicy: policyStore,
          settingsProfiles: profileStore,
        ).overrides,
        onDesktopHostProvider.overrideWithValue(false),
        browserCatalogProvider.overrideWithValue(FakeBrowserCatalog()),
        installedAppsProvider.overrideWith(
          (ref) async => [
            _app('Mail', uid: 1),
            _app('Calendar', uid: 1),
            _app('Chat', uid: 2),
            _app('Music', uid: 3),
            _app('Bank', uid: 4),
            _app('Game', uid: 5),
          ],
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1200, 2400),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.appSplitTunneling);
    await tester.pumpAndSettle();
  }

  Future<void> pickOut(WidgetTester tester) async {
    await tester.tap(find.byTooltip(l10n.appGroupSelect));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.appGroupSelectAll));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.appWaySeveral));
    await tester.pumpAndSettle();
  }

  Finder tile(String name) => find.widgetWithText(AppCheckboxTile, name);

  bool offered(WidgetTester tester, String name) =>
      tester.widget<AppCheckboxTile>(tile(name)).onChanged != null;

  String? said(WidgetTester tester, String name) =>
      tester.widget<AppCheckboxTile>(tile(name)).subtitle;

  List<String>? listOf(String id) => container
      .read(settingsProfilesControllerProvider)
      .value
      ?.byId(id)
      ?.apps
      ?.appPackages;

  List<String>? standardList() =>
      container.read(trafficPolicyControllerProvider).value?.appPackages;

  Future<void> apply(WidgetTester tester, int count) async {
    await tester.tap(find.widgetWithText(AppButton, l10n.appWayApply(count)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('each profile says what its own list would become', (
    tester,
  ) async {
    await open(tester);
    await pickOut(tester);

    expect(find.text(l10n.appWayGroupOff('Game')), findsOneWidget);
    expect(find.text(l10n.appWayCompanions('Calendar')), findsOneWidget);
    expect(said(tester, 'Work'), l10n.appWayAdd(l10n.appSplitOnlyListed, 1));
    expect(
      said(tester, 'Office'),
      l10n.appWayRemove(l10n.appSplitAllExcept, 1),
    );
    expect(
      said(tester, l10n.settingsProfileStandard),
      [
        l10n.appWayRemove(l10n.appSplitAllExcept, 2),
        l10n.appWayEmptied,
        l10n.appWayInheritors('Home'),
      ].join('\n'),
    );
    expect(said(tester, 'Home'), l10n.appWayInherited);
    expect(offered(tester, 'Home'), isFalse);

    await tester.tap(find.text(l10n.ruleDirectionBypass));
    await tester.pumpAndSettle();

    expect(
      said(tester, 'Work'),
      [
        l10n.appWayRemove(l10n.appSplitOnlyListed, 1),
        l10n.appWayEmptyOnly,
      ].join('\n'),
    );
    expect(said(tester, l10n.settingsProfileStandard), l10n.appWayAlready);
    expect(offered(tester, l10n.settingsProfileStandard), isFalse);
  });

  testWidgets('one press changes the picked profiles, one undo returns them', (
    tester,
  ) async {
    await open(tester);
    await pickOut(tester);

    await tester.tap(tile('Work'));
    await tester.tap(tile('Office'));
    await tester.pumpAndSettle();
    await apply(tester, 2);

    expect(listOf('only'), ['mail', 'chat']);
    expect(listOf('except'), ['music']);
    expect(standardList(), ['mail', 'chat', 'game']);
    expect(profileStore.saves, 1);
    expect(find.text(l10n.appWayDone(2)), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
    await tester.pumpAndSettle();

    expect(find.byType(AppWayScreen), findsNothing);
    expect(find.text(l10n.appWaySeveral), findsNothing);
    expect(listOf('only'), ['mail']);
    expect(listOf('except'), ['chat', 'music']);
  });

  testWidgets('an «only these» list is emptied after a question', (
    tester,
  ) async {
    await open(tester);
    await pickOut(tester);
    await tester.tap(find.text(l10n.ruleDirectionBypass));
    await tester.pumpAndSettle();
    await tester.tap(tile('Work'));
    await tester.pumpAndSettle();

    await apply(tester, 1);
    expect(find.text(l10n.appWayEmptyTitle), findsOneWidget);
    await tester.tap(
      find.text(
        MaterialLocalizations.of(
          tester.element(find.text(l10n.appWayEmptyTitle)),
        ).cancelButtonLabel,
      ),
    );
    await tester.pumpAndSettle();
    expect(listOf('only'), ['mail']);

    await apply(tester, 1);
    await tester.tap(find.text(l10n.commonApply));
    await tester.pumpAndSettle();
    expect(listOf('only'), isEmpty);
  });

  testWidgets('a refused write says so and keeps the choice', (tester) async {
    await open(tester);
    await pickOut(tester);
    await tester.tap(tile('Work'));
    await tester.pumpAndSettle();
    profileStore.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );

    await apply(tester, 1);
    await tester.pumpAndSettle();

    expect(find.byType(AppWayScreen), findsOneWidget);
    expect(tester.widget<AppCheckboxTile>(tile('Work')).value, isTrue);
    expect(listOf('only'), ['mail']);
  });

  testWidgets('going back keeps the apps picked out', (tester) async {
    await open(tester);
    await pickOut(tester);

    await tester.tap(find.text(l10n.appWayBack));
    await tester.pumpAndSettle();

    expect(find.text(l10n.appGroupSelectedCount(3)), findsOneWidget);
  });

  testWidgets('with the profiles off there is nowhere to send them', (
    tester,
  ) async {
    await preferences.setBool(profilesEnabledKey, false);
    await open(tester);

    await tester.tap(find.byTooltip(l10n.appGroupSelect));
    await tester.pumpAndSettle();

    expect(find.text(l10n.splitMoveTo), findsOneWidget);
    expect(find.text(l10n.appWaySeveral), findsNothing);
  });

  group('any app may be picked out', () {
    Future<void> begin(WidgetTester tester) async {
      await tester.tap(find.byTooltip(l10n.appGroupSelect));
      await tester.pumpAndSettle();
    }

    testWidgets('ticked or not, and stays off the list until sent', (
      tester,
    ) async {
      await open(tester);
      await begin(tester);

      expect(find.textContaining(l10n.appSplitListed), findsNWidgets(3));
      await tester.tap(find.text('Music'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.appGroupSelectedCount(1)), findsOneWidget);
      expect(standardList(), ['mail', 'chat', 'game']);

      await tester.tap(find.text(l10n.appWaySeveral));
      await tester.pumpAndSettle();
      expect(said(tester, 'Work'), l10n.appWayAdd(l10n.appSplitOnlyListed, 1));
      await tester.tap(tile('Work'));
      await tester.pumpAndSettle();
      await apply(tester, 1);

      expect(listOf('only'), ['mail', 'music']);
      expect(standardList(), ['mail', 'chat', 'game']);
      await tester.pumpAndSettle();
    });

    testWidgets('a category takes the listed ones and says why not the rest', (
      tester,
    ) async {
      await open(tester);
      await begin(tester);
      AppButton move() => tester.widget<AppButton>(
        find.widgetWithText(AppButton, l10n.splitMoveTo),
      );

      await tester.tap(find.text('Music'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.appGroupMoveListedOnly(1)), findsOneWidget);
      expect(move().onPressed, isNull);

      await tester.tap(find.text('Mail'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.splitMoveTo));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fun'));
      await tester.pumpAndSettle();

      final policy = container.read(trafficPolicyControllerProvider).value;
      expect(policy?.appGroupOf, {'game': 'g', 'mail': 'g'});
      expect(standardList(), ['mail', 'chat', 'game']);
      expect(find.text(l10n.appGroupSelectedCount(1)), findsOneWidget);
    });

    testWidgets('all that a search shows, beside those picked before', (
      tester,
    ) async {
      await open(tester);
      await begin(tester);
      await tester.tap(find.text('Chat'));
      await tester.enterText(find.byType(EditableText), 'm');
      await tester.pumpAndSettle();
      expect(find.text('Chat'), findsNothing);

      await tester.tap(find.byTooltip(l10n.splitFilters));
      await tester.pumpAndSettle();
      expect(find.text(l10n.appSplitTickAll), findsNothing);
      await tester.tap(find.text(l10n.appGroupSelectShown));
      await tester.pumpAndSettle();

      expect(find.text(l10n.appGroupSelectedCount(4)), findsOneWidget);
      expect(standardList(), ['mail', 'chat', 'game']);
    });

    testWidgets('by a Shift range over apps of no list', (tester) async {
      await open(tester);
      await begin(tester);
      await tester.tap(find.text('Bank'));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.text('Chat'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(find.text(l10n.appGroupSelectedCount(4)), findsOneWidget);
    });

    testWidgets('only where profiles are there to send it to', (tester) async {
      await preferences.setBool(profilesEnabledKey, false);
      await open(tester);
      await begin(tester);

      expect(find.text('Mail'), findsOneWidget);
      expect(find.text('Music'), findsNothing);
      expect(find.text(l10n.appSplitListed), findsNothing);
    });

    testWidgets('mirrored, narrow and at a large font', (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('ar')];
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      l10n = await AppLocalizations.delegate.load(const Locale('ar'));
      await open(tester, size: const Size(360, 800));
      await begin(tester);
      await tester.scrollUntilVisible(
        find.text('Bank'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Bank'));
      await tester.pumpAndSettle();

      expect(find.text(l10n.appGroupMoveListedOnly(1)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the streamer mode covers the names of apps and profiles', (
    tester,
  ) async {
    await open(tester);
    await pickOut(tester);
    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setCategories({
      PrivacyCategory.groupNames,
      PrivacyCategory.rules,
    });
    await privacy.setEnabled(enabled: true);
    await tester.pumpAndSettle();

    expect(find.text(l10n.appWayInherited), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppWayScreen),
        matching: find.textContaining(RegExp('Mail|Game|Work|Home|Calendar')),
      ),
      findsNothing,
    );
  });

  testWidgets('it holds up mirrored, narrow and at a large font', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('ar')];
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    l10n = await AppLocalizations.delegate.load(const Locale('ar'));
    await open(tester, size: const Size(360, 800));
    await pickOut(tester);

    expect(find.byType(AppWayScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
