import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/traffic/fake_browser_catalog.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

InstalledApp _app(String name) => InstalledApp(
  packageName: name.toLowerCase(),
  name: name,
  hasIcon: false,
  isLaunchable: true,
  isSystem: false,
);

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  const work = SettingsProfile(
    id: 'work',
    name: 'Work',
    apps: SessionApps(
      appsEnabled: true,
      appsMode: AppsMode.onlyListed,
      appPackages: ['chat'],
    ),
  );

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
    await preferences.setBool(profilesEnabledKey, true);
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(
          trafficPolicy: InMemorySecureStore(
            entries: <String, Object?>{
              PolicyKeys.policy: encodeTrafficPolicy(
                TrafficPolicy(
                  appsEnabled: true,
                  appPackages: const ['mail', 'chat', 'game'],
                  appGroups: const [
                    AppGroup(id: 'here', name: 'Letters'),
                    AppGroup(id: 'shared', name: 'Talks'),
                    AppGroup(id: 'off', name: 'Fun', enabled: false),
                  ],
                  appGroupOf: const {
                    'mail': 'here',
                    'chat': 'shared',
                    'game': 'off',
                  },
                ),
              ),
            },
          ),
          settingsProfiles: InMemorySecureStore(
            entries: storedProfilesDocument(
              const SettingsProfiles(profiles: [work]),
            ),
          ),
        ).overrides,
        onDesktopHostProvider.overrideWithValue(false),
        browserCatalogProvider.overrideWithValue(FakeBrowserCatalog()),
        installedAppsProvider.overrideWith(
          (ref) async => [_app('Mail'), _app('Chat'), _app('Game')],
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
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.appSplitTunneling);
    await tester.pumpAndSettle();
  }

  /// Picks [action] in the menu of the category [name] covers.
  Future<void> choose(WidgetTester tester, String name, String action) async {
    await open(tester);
    await tester.tap(find.text(name), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text(action));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  List<String> groups() => [
    for (final group
        in container.read(trafficPolicyControllerProvider).value!.appGroups)
      group.name,
  ];

  testWidgets('a category only the open list uses goes at once', (
    tester,
  ) async {
    await choose(tester, 'Letters', l10n.appGroupDeleteWithApps);

    expect(groups(), ['Talks', 'Fun']);
    await tester.pumpAndSettle();
  });

  testWidgets('one another profile lists is asked about, its name covered', (
    tester,
  ) async {
    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setCategories({
      PrivacyCategory.groupNames,
      PrivacyCategory.rules,
    });
    await privacy.setEnabled(enabled: true);
    await choose(tester, '•••••', l10n.appGroupDeleteWithApps);

    expect(find.textContaining('Work'), findsNothing);
    expect(
      find.text(
        '${l10n.appGroupDeleteLists('${l10n.settingsProfileStandard}, ••••')}\n'
        '${l10n.appGroupDeleteEmptied('••••')}',
      ),
      findsOneWidget,
    );
    expect(groups(), hasLength(3));

    await tester.tap(find.text(l10n.commonDelete));
    await tester.pumpAndSettle();

    expect(groups(), ['Letters', 'Fun']);
    expect(
      container
          .read(settingsProfilesControllerProvider)
          .value
          ?.byId('work')
          ?.apps
          ?.appPackages,
      isEmpty,
    );
  });

  Future<void> switchOff(String name) async {
    final controller = container.read(trafficPolicyControllerProvider.notifier);
    final policy = await container.read(trafficPolicyControllerProvider.future);
    await controller.toggleAppGroup(
      policy.appGroups.singleWhere((group) => group.name == name),
      enabled: false,
    );
  }

  Map<String, String> filed() =>
      container.read(trafficPolicyControllerProvider).value!.appGroupOf;

  /// Opens the category [name] and takes [app] out of it by the app's menu.
  Future<void> takeOut(WidgetTester tester, String name, String app) async {
    await open(tester);
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
    await tester.tap(find.text(app), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.splitTakeOut));
    await tester.pumpAndSettle();
  }

  testWidgets('an app taken out of one switched off asks where another '
      'profile would act on it', (tester) async {
    await switchOff('Talks');
    await takeOut(tester, 'Talks', 'Chat');

    expect(
      find.text(l10n.appGroupWakeActs('${l10n.settingsProfileStandard}, Work')),
      findsOneWidget,
    );
    expect(filed(), contains('chat'));

    await tester.tap(find.text(l10n.splitTakeOut));
    await tester.pumpAndSettle();
    expect(filed(), isNot(contains('chat')));
  });

  testWidgets('one only the open list holds is taken out at once', (
    tester,
  ) async {
    await takeOut(tester, 'Fun', 'Game');

    expect(filed(), isNot(contains('game')));
  });

  testWidgets('dissolving one switched off says its apps act again', (
    tester,
  ) async {
    await choose(tester, 'Fun', l10n.appGroupDissolve);

    expect(
      find.text(l10n.appGroupDissolveActs(l10n.settingsProfileStandard)),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(groups(), hasLength(3));
  });
}
