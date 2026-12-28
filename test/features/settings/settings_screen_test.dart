import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/session_policy.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/update_release.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/settings/settings_tile.dart';
import 'package:verqis_client/features/settings/settings_tiles_providers.dart';
import 'package:verqis_client/features/settings/settings_tiles_skin_providers.dart';
import 'package:verqis_client/domain/settings/settings_tiles_skin.dart';
import 'package:verqis_client/features/settings/update_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_section.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> pumpSettings(
    WidgetTester tester, {
    bool trustedNetworks = true,
    UpdateState update = const UpdateCurrent(),
    Server? server,
    bool namesHidden = false,
    SettingsProfiles? profiles,
    Map<String, Object?>? servers,
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    if (profiles != null) await preferences.setBool(profilesEnabledKey, true);
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, status: null).overrides,
        ...TestStores(
          servers: InMemorySecureStore(entries: servers),
          settingsProfiles: InMemorySecureStore(
            entries: storedProfilesDocument(profiles ?? SettingsProfiles.empty),
          ),
        ).overrides,
        onDesktopHostProvider.overrideWithValue(false),
        dualPathSupportedProvider.overrideWithValue(false),
        trustedNetworksSupportedProvider.overrideWithValue(trustedNetworks),
        updateControllerProvider.overrideWith(() => _SettledUpdate(update)),
        if (server != null) activeServerProvider.overrideWithValue(server),
        for (final category in PrivacyCategory.values)
          privacyHidesProvider(category).overrideWithValue(namesHidden),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await channel.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
  }

  Finder tile(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(AppListTile));

  testWidgets('the list holds the screens this device has', (tester) async {
    await pumpSettings(tester, trustedNetworks: false);

    expect(tile(l10n.screenDns), findsOneWidget);
    expect(tile(l10n.screenTrustedNetworks), findsNothing);
  });

  testWidgets('each screen stands in its group', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 2400);
    addTearDown(tester.view.reset);
    await pumpSettings(tester);

    Finder section(String label) =>
        find.ancestor(of: find.text(label), matching: find.byType(AppSection));
    expect(
      find.descendant(
        of: section(l10n.settingsGroupTunnel),
        matching: tile(l10n.screenDns),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: section(l10n.settingsGroupData),
        matching: tile(l10n.screenAbout),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the tunnel group names the server unless names are hidden', (
    tester,
  ) async {
    final server = decodeServer(id: 'a', json: amneziaServerJson());
    await pumpSettings(tester, server: server);

    expect(
      find.textContaining('${l10n.settingsGroupTunnel} · ${server.name}'),
      findsOneWidget,
    );
  });

  testWidgets('a hidden server name stays out of the tunnel group', (
    tester,
  ) async {
    final server = decodeServer(id: 'a', json: amneziaServerJson());
    await pumpSettings(tester, server: server, namesHidden: true);

    expect(find.textContaining(server.name), findsNothing);
    expect(find.textContaining('${l10n.settingsGroupTunnel} · '), findsOne);
  });

  testWidgets('the profiles stay out of sight until switched on', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 3000);
    addTearDown(tester.view.reset);
    await pumpSettings(tester);

    expect(find.text(l10n.settingsProfiles), findsNothing);
  });

  testWidgets('a profile picked below is what the settings above edit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 3000);
    addTearDown(tester.view.reset);
    await pumpSettings(
      tester,
      profiles: const SettingsProfiles(
        profiles: [SettingsProfile(id: 'p1', name: 'Work', dns: SessionDns())],
      ),
    );

    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();

    expect(container.read(editedProfileIdProvider), 'p1');
    expect(
      find.text(
        '${l10n.settingsGroupTunnel} · ${l10n.settingsGroupProfile('Work')}',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tile(l10n.screenDns),
        matching: find.text(l10n.settingsSectionOwn),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tile(l10n.screenAbout),
        matching: find.text(l10n.settingsSectionDevice),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text(l10n.settingsProfileStandard));
    await tester.pumpAndSettle();

    expect(container.read(editedProfileIdProvider), isNull);
  });

  testWidgets('holding a profile opens it, and a ticked server is given it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 3000);
    addTearDown(tester.view.reset);
    await pumpSettings(
      tester,
      profiles: const SettingsProfiles(
        profiles: [SettingsProfile(id: 'p1', name: 'Work')],
      ),
      servers: {
        StorageKeys.serversList: <Object?>[
          amneziaServerJson(name: 'Office')..[storedServerIdKey] = 'office',
        ],
      },
    );

    await tester.longPress(find.text('Work'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Office'));
    await tester.pumpAndSettle();

    expect(container.read(settingsProfilesControllerProvider).value?.servers, {
      'office': 'p1',
    });
  });

  testWidgets('the streamer mode covers the name of a profile and of what '
      'runs under it', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 3000);
    addTearDown(tester.view.reset);
    await pumpSettings(
      tester,
      namesHidden: true,
      profiles: const SettingsProfiles(
        profiles: [SettingsProfile(id: 'p1', name: 'Work')],
      ),
    );
    await container
        .read(serversControllerProvider.notifier)
        .createGroup('Friends');
    container.read(editedProfileIdProvider.notifier).edit('p1');
    await tester.pumpAndSettle();
    void nothingNamed() {
      expect(find.textContaining(RegExp('Work|Friends')), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Work|Friends')), findsNothing);
    }

    final avatar = find.text(PrivateText.dotsFor('Work'));
    expect(avatar, findsOneWidget);
    nothingNamed();

    await tester.longPress(avatar);
    await tester.pumpAndSettle();
    expect(find.text(l10n.settingsProfileGroups), findsOneWidget);
    expect(find.text(PrivateText.dotsFor('Friends')), findsOneWidget);
    expect(
      tester
          .widget<AppTextField>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is AppTextField &&
                  widget.header == l10n.settingsProfileName,
            ),
          )
          .privacy,
      PrivacyCategory.groupNames,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.data ?? '').contains(RegExp('Work|Friends')),
      ),
      findsNothing,
    );
    semantics.dispose();
  });

  testWidgets('a found update leads to where it is installed', (tester) async {
    await pumpSettings(tester, update: UpdateAvailable(_release));

    await tester.tap(find.text(l10n.updateAvailable('2026.12.8')));
    await tester.pumpAndSettle();

    expect(
      container.read(routerProvider).state.uri.toString(),
      SettingLink.aboutUpdates.location,
    );
  });

  testWidgets('a found update is installed from its banner', (tester) async {
    _installs.clear();
    await pumpSettings(tester, update: UpdateAvailable(_release));

    await tester.tap(find.widgetWithText(AppButton, l10n.updateInstallNow));
    await tester.pumpAndSettle();

    expect(_installs, hasLength(1));
    expect(container.read(routerProvider).state.uri.path, AppRoutes.settings);
  });

  testWidgets('a downloading update shows how far it got', (tester) async {
    await pumpSettings(
      tester,
      update: UpdateInstalling(_release, received: 30, total: 120),
    );

    expect(find.text(l10n.updateDownloading(25)), findsOneWidget);
  });

  testWidgets('no update, no banner', (tester) async {
    await pumpSettings(tester);

    expect(find.text(l10n.settingsUpdateWhere(l10n.screenAbout)), findsNothing);
  });

  testWidgets('nothing pinned offers a tile, and the sheet pins one', (
    tester,
  ) async {
    await pumpSettings(tester);

    await tester.tap(find.text(l10n.settingsTilesEmpty));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(l10n.settingsTileTraffic));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.settingsTileTraffic));
    await tester.pumpAndSettle();
    container.read(routerProvider).pop();
    await tester.pumpAndSettle();

    expect(container.read(settingsTilesControllerProvider), const [
      SettingsTile(StatusTile(SettingsStatus.traffic), SettingsTileSize.wide),
    ]);
    expect(find.text(l10n.settingsTilesEmpty), findsNothing);
    expect(find.text(l10n.settingsTileNotConnected), findsOneWidget);
  });

  testWidgets('a pinned section opens from its tile', (tester) async {
    await pumpSettings(tester);
    await container
        .read(settingsTilesControllerProvider.notifier)
        .pin(const LinkTile(SettingLink.dns));
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.screenDns).first);
    await tester.pumpAndSettle();

    expect(
      container.read(routerProvider).state.uri.toString(),
      SettingLink.dns.location,
    );
  });

  testWidgets('a switch tile turns its feature on and lights up', (
    tester,
  ) async {
    await pumpSettings(tester);
    await container
        .read(settingsTilesControllerProvider.notifier)
        .pin(const SwitchTile(SettingsSwitch.splitTunneling));
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.screenSplitTunneling).first);
    await tester.pumpAndSettle();

    expect(
      container.read(trafficPolicyControllerProvider).value?.rulesEnabled,
      isTrue,
    );
    expect(
      tester.getSemantics(find.text(l10n.screenSplitTunneling).first),
      isSemantics(isToggled: true, hasToggledState: true),
    );
  });

  testWidgets('holding a switch tile opens its section', (tester) async {
    await pumpSettings(tester);
    await container
        .read(settingsTilesControllerProvider.notifier)
        .pin(const SwitchTile(SettingsSwitch.splitTunneling));
    await tester.pumpAndSettle();

    await tester.longPress(find.text(l10n.screenSplitTunneling).first);
    await tester.pumpAndSettle();

    expect(
      container.read(routerProvider).state.uri.toString(),
      SettingLink.splitTunneling.location,
    );
  });

  testWidgets('the connection tile with nothing to connect leads home', (
    tester,
  ) async {
    await pumpSettings(tester);
    await container
        .read(settingsTilesControllerProvider.notifier)
        .pin(const StatusTile(SettingsStatus.connection));
    await tester.pumpAndSettle();

    expect(find.text(l10n.homeStateDisconnected), findsOneWidget);
    await tester.tap(find.text(l10n.homeStateDisconnected));
    await tester.pumpAndSettle();

    expect(container.read(routerProvider).state.uri.path, AppRoutes.home);
  });

  testWidgets('the connection tile says the tunnel is up', (tester) async {
    await pumpSettings(tester);
    await container
        .read(settingsTilesControllerProvider.notifier)
        .pin(const StatusTile(SettingsStatus.connection));

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump();

    expect(find.text(l10n.homeStateConnected), findsOneWidget);
  });

  testWidgets('the sheet finds a setting to pin, and its tile opens it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 700);
    addTearDown(tester.view.reset);
    await pumpSettings(tester);

    await tester.tap(find.text(l10n.settingsTilesEmpty));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextField),
      ),
      'packet size',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.connectionMtuTitle));
    await tester.pumpAndSettle();
    container.read(routerProvider).pop();
    await tester.pumpAndSettle();

    expect(container.read(settingsTilesControllerProvider), const [
      SettingsTile(LinkTile(SettingLink.connectionMtu), SettingsTileSize.small),
    ]);
    await tester.tap(find.text(l10n.connectionMtuTitle));
    await tester.pumpAndSettle();
    expect(
      container.read(routerProvider).state.uri.toString(),
      SettingLink.connectionMtu.location,
    );
  });

  testWidgets('every skin draws tiles of each kind and size, edited or not', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 2400);
    addTearDown(tester.view.reset);
    await pumpSettings(tester);
    final tiles = container.read(settingsTilesControllerProvider.notifier);
    for (final content in const [
      StatusTile(SettingsStatus.connection),
      SwitchTile(SettingsSwitch.killSwitch),
      SwitchTile(SettingsSwitch.dpiBypass),
      StatusTile(SettingsStatus.server),
      LinkTile(SettingLink.dns),
      LinkTile(SettingLink.connectionMtu),
      StatusTile(SettingsStatus.traffic),
    ]) {
      await tiles.pin(content);
    }
    await tiles.resize(const SwitchTile(SettingsSwitch.dpiBypass));
    await tiles.resize(const LinkTile(SettingLink.dns));
    await tiles.resize(const StatusTile(SettingsStatus.traffic));
    await tester.pumpAndSettle();
    final skins = container.read(settingsTilesSkinControllerProvider.notifier);

    for (final editing in [false, true]) {
      if (editing) {
        await tester.tap(find.byTooltip(l10n.settingsTilesEdit));
      }
      for (final skin in SettingsTilesSkin.values) {
        await skins.set(skin);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: '$skin $editing');
      }
    }
  });

  testWidgets('the panel holds the tiles on one card until they are edited', (
    tester,
  ) async {
    await pumpSettings(tester);
    final tiles = container.read(settingsTilesControllerProvider.notifier);
    await tiles.pin(const LinkTile(SettingLink.dns));
    await tiles.pin(const LinkTile(SettingLink.connectionMtu));
    await tester.pumpAndSettle();

    Finder cardOf(String title) => find.ancestor(
      of: find.text(title).first,
      matching: find.byType(AppCard),
    );
    expect(
      tester.widget(cardOf(l10n.screenDns).first),
      same(tester.widget(cardOf(l10n.connectionMtuTitle).first)),
    );

    await tester.tap(find.byTooltip(l10n.settingsTilesEdit));
    await tester.pumpAndSettle();

    expect(
      tester.widget(cardOf(l10n.screenDns).first),
      isNot(same(tester.widget(cardOf(l10n.connectionMtuTitle).first))),
    );
  });

  testWidgets('editing takes a tile away', (tester) async {
    await pumpSettings(tester);
    await container
        .read(settingsTilesControllerProvider.notifier)
        .pin(const StatusTile(SettingsStatus.traffic));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.settingsTilesEdit));
    await tester.pumpAndSettle();
    await tester.tap(
      find.bySemanticsLabel(l10n.settingsTileRemove(l10n.settingsTileTraffic)),
    );
    await tester.pumpAndSettle();

    expect(container.read(settingsTilesControllerProvider), isEmpty);
    expect(find.text(l10n.settingsTilesEditHint), findsOneWidget);
  });

  testWidgets('a query lists what it names and the way to each', (
    tester,
  ) async {
    await pumpSettings(tester);

    await tester.enterText(find.byType(TextField), 'packet size');
    await tester.pumpAndSettle();

    expect(tile(l10n.screenDns), findsNothing);
    expect(
      find.descendant(
        of: tile(l10n.connectionMtuTitle),
        matching: find.text(l10n.screenConnection),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a query under a profile names the profile and whose each result '
      'is', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 3000);
    addTearDown(tester.view.reset);
    await pumpSettings(
      tester,
      profiles: const SettingsProfiles(
        profiles: [SettingsProfile(id: 'p1', name: 'Work', dns: SessionDns())],
      ),
    );
    container.read(editedProfileIdProvider.notifier).edit('p1');
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'dns');
    await tester.pumpAndSettle();

    expect(
      find.text(
        '${l10n.settingsGroupTunnel} · ${l10n.settingsGroupProfile('Work')}',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tile(l10n.screenDns),
        matching: find.textContaining(l10n.settingsSectionOwn),
      ),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), 'packet size');
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: tile(l10n.connectionMtuTitle),
        matching: find.textContaining(l10n.settingsSectionInherited),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a query without a profile says nothing of scope', (
    tester,
  ) async {
    await pumpSettings(tester);

    await tester.enterText(find.byType(TextField), 'dns');
    await tester.pumpAndSettle();

    expect(find.textContaining(l10n.settingsSectionOwn), findsNothing);
    expect(find.textContaining(l10n.settingsSectionDevice), findsNothing);
  });

  testWidgets('a query on the wrong layout says what it was read as', (
    tester,
  ) async {
    await pumpSettings(tester);

    await tester.enterText(find.byType(TextField), 'зфслуе ышяу');
    await tester.pumpAndSettle();

    expect(find.text(l10n.settingsSearchOtherLayout('packet size')), findsOne);
    expect(tile(l10n.connectionMtuTitle), findsOneWidget);
  });

  testWidgets('the tile picker finds what the list does, switched off or '
      'typed on the wrong layout', (tester) async {
    await pumpSettings(tester);
    final bypass = container.read(dpiBypassEnabledControllerProvider.notifier);
    Future<void> type(Finder field, String query) async {
      await tester.enterText(field, query);
      await tester.pumpAndSettle();
    }

    await bypass.set(enabled: true);
    await type(find.byType(TextField), 'dpiBypass.services');
    expect(tile(l10n.dpiServicesTitle), findsOneWidget);
    await bypass.set(enabled: false);
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.settingsSearchWaits(l10n.dpiBypassEnabled)),
      findsOneWidget,
    );
    await type(find.byType(TextField), '');

    await tester.tap(find.text(l10n.settingsTilesAdd));
    await tester.pumpAndSettle();
    await bypass.set(enabled: true);
    await type(find.byType(TextField).last, 'dpiBypass.services');
    expect(tile(l10n.dpiServicesTitle), findsOneWidget);
    await bypass.set(enabled: false);
    await tester.pumpAndSettle();
    expect(tile(l10n.dpiServicesTitle), findsNothing);

    await type(find.byType(TextField).last, 'зфслуе ышяу');
    expect(tile(l10n.connectionMtuTitle), findsOneWidget);
  });

  testWidgets('a query that names nothing says so', (tester) async {
    await pumpSettings(tester);

    await tester.enterText(find.byType(TextField), 'no such setting');
    await tester.pumpAndSettle();

    expect(find.text(l10n.commonNothingFound), findsOneWidget);
  });

  testWidgets('a setting hidden behind a switch leads to the switch and turns '
      'nothing on', (tester) async {
    await pumpSettings(tester);

    await tester.enterText(find.byType(TextField), 'connection.freezeProbe');
    await tester.pumpAndSettle();
    expect(find.text(l10n.commonNothingFound), findsNothing);
    expect(
      find.text(l10n.settingsSearchWaits(l10n.connectionFallbackTitle)),
      findsOneWidget,
    );
    await tester.tap(tile(l10n.connectionFreezeProbeTitle));
    await tester.pumpAndSettle();

    expect(
      container.read(routerProvider).state.uri.toString(),
      SettingLink.connectionFallback.location,
    );
    expect(
      container.read(connectionFallbackEnabledControllerProvider),
      isFalse,
    );
  });

  testWidgets('a result opens its screen with the setting in view', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 700);
    addTearDown(tester.view.reset);
    await pumpSettings(tester);

    await tester.enterText(find.byType(TextField), 'packet size');
    await tester.pumpAndSettle();
    await tester.tap(tile(l10n.connectionMtuTitle));
    await tester.pumpAndSettle();

    expect(
      container.read(routerProvider).state.uri.toString(),
      SettingLink.connectionMtu.location,
    );
    final window = Offset.zero & tester.view.physicalSize;
    expect(
      window.contains(tester.getCenter(find.text(l10n.connectionMtuTitle))),
      isTrue,
    );
  });
}

final UpdateRelease _release = UpdateRelease(
  version: ReleaseVersion(2026, 12, 8, 0),
  signed: DateTime.utc(2026, 12, 8),
  assets: const {},
  manifest: '{}',
  signature: '',
);

/// Settled before the screen opens: a check of its own would toast over it.
final List<UpdateState> _installs = [];

final class _SettledUpdate extends UpdateController {
  _SettledUpdate(this._state);

  final UpdateState _state;

  @override
  UpdateState build() => _state;

  @override
  ({ReleaseVersion promised, bool arrived})? start() => null;

  @override
  Future<void> install() async => _installs.add(_state);
}
