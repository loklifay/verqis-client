import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/features/traffic/app_way_screen.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/settings/settings_profiles_repository.dart';
import 'package:verqis_client/data/traffic/control_routes.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/live_answer.dart';
import 'package:verqis_client/domain/server/local_session.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/dns_screen.dart';
import 'package:verqis_client/features/settings/profile_draft_providers.dart';
import 'package:verqis_client/features/settings/profile_draft_screen.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_change.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_status_pill.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late InMemorySecureStore profileStore;
  late ProviderContainer container;
  late List<InstalledApp> installed;
  late List<ControlCheck> controls;

  const work = SettingsProfile(
    id: 'work',
    name: 'Work',
    rules: SessionRules(),
    dns: SessionDns(primaryDns: '198.51.100.53'),
    network: SessionNetwork(),
  );

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    installed = const [];
    controls = const [];
    profileStore = InMemorySecureStore(
      entries: storedProfilesDocument(
        const SettingsProfiles(
          profiles: [work],
          servers: {localSessionId: 'work'},
        ),
      ),
    );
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
        ...TestStores(settingsProfiles: profileStore).overrides,
        onDesktopHostProvider.overrideWithValue(false),
        nameRoutingProvider.overrideWithValue(true),
        installedAppsProvider.overrideWith((ref) async => installed),
        profileDraftControlsProvider('work').overrideWith((ref) => controls),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  ProfileDrafts drafts() => container.read(profileDraftsProvider.notifier);

  SettingsProfile? stored() =>
      container.read(settingsProfilesControllerProvider).value?.byId('work');

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(400, 1600),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(editedProfileIdProvider.notifier).edit('work');
    container.read(routerProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
  }

  Future<void> editDnsAndRules() async {
    final policies = container.read(trafficPolicyControllerProvider.notifier);
    await policies.setResolvers(primary: '192.0.2.53');
    await policies.addRule(
      const TrafficRule(
        kind: RuleKind.zone,
        value: 'stand.example',
        direction: RuleDirection.bypass,
      ),
    );
  }

  /// The draft of `Work` with two sections edited, on its screen.
  Future<void> openDraft(WidgetTester tester, {Size? size}) async {
    await start(tester, size: size ?? const Size(400, 1600));
    drafts().begin('work');
    await editDnsAndRules();
    unawaited(
      container
          .read(routerProvider)
          .push(AppRoutes.profileDraft, extra: 'work'),
    );
    await tester.pumpAndSettle();
  }

  Finder button(String label) => find.widgetWithText(AppButton, label);

  VoidCallback? pressOf(WidgetTester tester, String label) =>
      tester.widget<AppButton>(button(label)).onPressed;

  testWidgets('opened from the settings of a profile, it marks the rows it '
      'holds edits of', (tester) async {
    await start(tester);
    expect(find.byType(AppStatusPill), findsNothing);

    await tester.tap(find.text(l10n.profileDraftBegin));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileDraftScreen), findsOneWidget);
    expect(pressOf(tester, l10n.commonApply), isNull);

    container.read(routerProvider).pop();
    await editDnsAndRules();
    await tester.pumpAndSettle();

    expect(find.text(l10n.profileDraftChanged(2)), findsOneWidget);
    for (final (title, marked) in [
      (l10n.screenDns, true),
      (l10n.screenSplitTunneling, true),
      (l10n.screenConnection, false),
    ]) {
      expect(
        find.descendant(
          of: find.widgetWithText(AppListTile, title),
          matching: find.text(l10n.profileDraftMark),
        ),
        marked ? findsOneWidget : findsNothing,
        reason: title,
      );
    }
  });

  testWidgets('the screen of a section says where its edits go', (
    tester,
  ) async {
    await start(tester);
    drafts().begin('work');
    container.read(routerProvider).go(AppRoutes.dns);
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.profileDraftHere));
    await tester.pumpAndSettle();

    expect(find.byType(ProfileDraftScreen), findsOneWidget);
  });

  testWidgets('each edited section is shown before and after', (tester) async {
    await openDraft(tester);

    final open = l10n.dnsTransportPlain;
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is AppChange &&
            widget.was == '198.51.100.53 · $open' &&
            widget.now == '192.0.2.53 · $open',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('stand.example'), findsOneWidget);
    expect(find.text(l10n.profileDraftSessionApart), findsOneWidget);
    expect(find.text(l10n.profileDraftUntouched), findsOneWidget);
  });

  testWidgets('a control name the draft turns is told of, and applying stays '
      'free', (tester) async {
    await openDraft(tester);
    expect(find.text(l10n.screenControlNames), findsNothing);

    controls = const [
      ControlCheck(
        profileId: 'work',
        name: 'portal.example',
        expected: RuleDirection.bypass,
        before: ControlVerdict(way: RuleDirection.bypass),
        after: ControlVerdict(way: RuleDirection.tunnel),
      ),
      ControlCheck(
        profileId: 'work',
        name: 'www.example.org',
        expected: RuleDirection.bypass,
        before: ControlVerdict(way: RuleDirection.bypass),
        after: ControlVerdict(),
      ),
    ];
    container.invalidate(profileDraftControlsProvider);
    await tester.pumpAndSettle();

    expect(find.text(l10n.profileDraftControls(1)), findsOneWidget);
    expect(find.text(l10n.profileDraftControlsUnsettled(1)), findsOneWidget);
    expect(
      find.text(
        'portal.example · ${l10n.ruleDirectionTunnel} · '
        '${l10n.ruleDraftByDefault}',
      ),
      findsOneWidget,
    );
    expect(pressOf(tester, l10n.commonApply), isNotNull);

    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setCategories({PrivacyCategory.rules});
    await privacy.setEnabled(enabled: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('portal.example'), findsNothing);
  });

  testWidgets('the apps that move are counted, and listed on a tap', (
    tester,
  ) async {
    installed = const [
      InstalledApp(
        packageName: 'com.example.mail',
        name: 'Mail',
        hasIcon: false,
        isLaunchable: true,
        isSystem: false,
      ),
    ];
    await openDraft(tester);
    await drafts().setSectionOwned(
      'work',
      ProfileSection.apps,
      own: true,
      standard: const SessionPolicy(),
      standardNetwork: const SessionNetwork(),
    );
    final policies = container.read(trafficPolicyControllerProvider.notifier);
    await policies.setAppsEnabled(enabled: true);
    await policies.setAppPackages(['com.example.mail']);
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.profileDraftAppsMove(1)));
    await tester.pumpAndSettle();

    expect(
      find.text(
        '${l10n.ruleDirectionBypass} · '
        '${l10n.providerRulesWas(l10n.ruleDirectionTunnel)}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('applied, it is stored at once and closes', (tester) async {
    await openDraft(tester);

    await tester.tap(button(l10n.commonApply));
    await tester.pumpAndSettle();

    expect(find.byType(ProfileDraftScreen), findsNothing);
    expect(profileStore.saves, 1);
    expect(stored()?.dns?.primaryDns, '192.0.2.53');
    expect(find.text(l10n.profileDraftBegin), findsOneWidget);
  });

  testWidgets('applied from under another screen, it closes neither', (
    tester,
  ) async {
    await openDraft(tester);
    await container
        .read(serversControllerProvider.notifier)
        .activate(localSessionId);
    await container.read(connectionStateControllerProvider.notifier).connect();
    channel.emitStatus(ConnectionStatus.connected);
    await tester.pumpAndSettle();
    final answer = channel.reconfigureHeld = Completer<bool>();
    await tester.tap(button(l10n.commonApply));
    await tester.pump();

    unawaited(container.read(routerProvider).push(AppRoutes.dns));
    await tester.pumpAndSettle();
    answer.complete(true);
    await tester.pumpAndSettle();

    expect(find.byType(DnsScreen), findsOneWidget);
    expect(stored()?.dns?.primaryDns, '192.0.2.53');

    await container
        .read(connectionFallbackControllerProvider.notifier)
        .disconnect();
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  });

  testWidgets('a discarded draft asks first and stores nothing', (
    tester,
  ) async {
    await openDraft(tester);

    await tester.tap(button(l10n.commonReset));
    await tester.pumpAndSettle();
    expect(find.text(l10n.profileDraftDiscardTitle), findsOneWidget);
    await tester.holdToConfirm(find.text(l10n.commonReset).last);
    await tester.pumpAndSettle();

    expect(find.byType(ProfileDraftScreen), findsNothing);
    expect(container.read(profileDraftProvider('work')), isNull);
    expect(profileStore.saves, 0);
  });

  testWidgets('a section stored by another hand is settled before the draft '
      'applies', (tester) async {
    await openDraft(tester);
    await SettingsProfilesRepository(profileStore).update(
      (profiles) => profiles.withProfile(
        work.copyWith(dns: const SessionDns(primaryDns: '203.0.113.53')),
      ),
    );
    container.invalidate(settingsProfilesControllerProvider);
    await tester.pumpAndSettle();

    expect(find.text(l10n.profileDraftConflict), findsOneWidget);
    expect(pressOf(tester, l10n.commonApply), isNull);

    await tester.tap(button(l10n.profileDraftKeepStored));
    await tester.pumpAndSettle();
    expect(find.text(l10n.profileDraftConflict), findsNothing);
    expect(find.textContaining('192.0.2.53'), findsNothing);

    await tester.tap(button(l10n.commonApply));
    await tester.pumpAndSettle();
    expect(stored()?.dns?.primaryDns, '203.0.113.53');
    expect(stored()?.rules?.rules, hasLength(1));
  });

  testWidgets('a refusal by the session offers a reconnect or the next '
      'connection', (tester) async {
    await openDraft(tester);
    await container
        .read(serversControllerProvider.notifier)
        .activate(localSessionId);
    channel
      ..reconfigureAnswer = false
      ..reconfigureWaitsFor = LiveWait.dns;
    await container.read(connectionStateControllerProvider.notifier).connect();
    channel.emitStatus(ConnectionStatus.connected);
    await tester.pumpAndSettle();
    expect(find.text(l10n.profileDraftSessionRunning), findsOneWidget);

    await tester.tap(button(l10n.commonApply));
    await tester.pumpAndSettle();

    expect(find.text(l10n.profileDraftNeedsReconnect), findsOneWidget);
    expect(find.text(l10n.liveWaitDns), findsOneWidget);
    expect(button(l10n.commonReconnect), findsOneWidget);
    expect(profileStore.saves, 0);

    await tester.tap(button(l10n.ruleDraftSaveForReconnect));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileDraftScreen), findsNothing);
    expect(profileStore.saves, 1);
    expect(channel.reconfiguredWith, hasLength(1));

    await container
        .read(connectionFallbackControllerProvider.notifier)
        .disconnect();
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  });

  testWidgets('leaving the app over a draft asks first', (tester) async {
    await openDraft(tester);
    container.read(routerProvider).go(AppRoutes.home);
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text(l10n.profileDraftLeaveTitle), findsOneWidget);
    await tester.tap(button(l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(container.read(profileDraftProvider('work')), isNotNull);
  });

  testWidgets('the streamer mode covers every name a draft, its questions and '
      'its messages tell', (tester) async {
    const secrets = [
      'Work',
      'Homelab',
      'Public list',
      'stand.example',
      'nas.example',
      'com.example.mail',
      'mail',
    ];
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: 'home',
            json: amneziaServerJson(name: 'Homelab'),
          ),
        );
    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setCategories({...PrivacyCategory.values});
    await privacy.setEnabled(enabled: true);
    await container
        .read(settingsProfilesControllerProvider.notifier)
        .assignServer('home', 'work');

    void covered(String where) {
      final shown = [
        for (final text in tester.widgetList<RichText>(
          find.byType(RichText, skipOffstage: false),
        ))
          text.text.toPlainText(),
        for (final node in tester.widgetList<Semantics>(
          find.byType(Semantics, skipOffstage: false),
        ))
          ?node.properties.label,
      ];
      for (final secret in secrets) {
        expect(
          shown.where((text) => RegExp('\\b$secret\\b').hasMatch(text)),
          isEmpty,
          reason: '$secret on $where',
        );
      }
    }

    await openDraft(tester);
    await drafts().setSectionOwned(
      'work',
      ProfileSection.apps,
      own: true,
      standard: const SessionPolicy(),
      standardNetwork: const SessionNetwork(),
    );
    final policies = container.read(trafficPolicyControllerProvider.notifier);
    await policies.setAppPackages(['com.example.mail']);
    await policies.addGroup('Public list');
    await policies.saveDnsRecord(
      const DnsRecord(name: 'nas.example', ipv4: '192.0.2.9'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppChange), findsAtLeast(4));
    expect(find.text(PrivateText.dotsFor('Homelab')), findsOneWidget);
    covered('the draft');

    await tester.tap(button(l10n.commonReset));
    await tester.pumpAndSettle();
    covered('the question of discarding');
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();

    container.read(routerProvider).go(AppRoutes.home);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(l10n.profileDraftLeaveTitle), findsOneWidget);
    covered('the question of leaving');
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();

    container.read(routerProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
    covered('the settings');
    unawaited(
      container
          .read(routerProvider)
          .push(AppRoutes.profileDraft, extra: 'work'),
    );
    await tester.pumpAndSettle();
    await tester.tap(button(l10n.commonApply));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(l10n.profileDraftApplied), findsOneWidget);
    covered('the message');
    await tester.pumpAndSettle();
  });

  for (final direction in ['en', 'ar']) {
    testWidgets('fits a narrow screen with large text ($direction)', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.platformDispatcher.localesTestValue = [Locale(direction)];
      addTearDown(tester.platformDispatcher.clearAllTestValues);

      await openDraft(tester, size: const Size(320, 640));

      expect(tester.takeException(), isNull);
      expect(find.byType(ProfileDraftScreen), findsOneWidget);
      container.read(routerProvider).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  group('a pair of resolvers typed under a draft', () {
    Future<void> type(WidgetTester tester) async {
      await start(tester);
      drafts().begin('work');
      unawaited(container.read(routerProvider).push(AppRoutes.dns));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '198.51.100.53'),
        '192.0.2.53',
      );
      await tester.pumpAndSettle();
    }

    testWidgets('saved, goes into the draft', (tester) async {
      await type(tester);

      await tester.tap(button(l10n.dnsPairSave));
      await tester.pumpAndSettle();

      expect(profileStore.saves, 0);
      expect(
        container
            .read(profileDraftProvider('work'))
            ?.draft
            .edited
            .dns
            ?.primaryDns,
        '192.0.2.53',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l10n.dnsPairLeaveTitle), findsNothing);
    });

    testWidgets('and left, asks of the pair alone', (tester) async {
      await type(tester);
      await container.read(editedSessionNetworkProvider.notifier).setMtu(1360);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text(l10n.dnsPairLeaveTitle), findsOneWidget);
      expect(find.text(l10n.profileDraftLeaveTitle), findsNothing);
      await tester.tap(find.text(l10n.dnsPairLeave));
      await tester.pumpAndSettle();
      expect(find.text(l10n.profileDraftLeaveTitle), findsNothing);
      expect(container.read(profileDraftProvider('work'))?.draft.touched, {
        ProfileSection.network,
      });
    });
  });

  testWidgets('one way for several profiles tells of the draft beside the '
      'stored list', (tester) async {
    await start(tester);
    drafts().begin('work');
    await drafts().revise(
      'work',
      (profile) => Result.success(profile.copyWith(apps: const SessionApps())),
    );
    await container
        .read(settingsProfilesControllerProvider.notifier)
        .editProfile(
          'work',
          (profile) => profile.copyWith(apps: const SessionApps()),
        );
    await editDnsAndRules();
    const AppWayPick pick = (apps: {'com.example.mail'});
    unawaited(
      container.read(routerProvider).push(AppRoutes.appWay, extra: pick),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining(
        '${l10n.profileDraftTitle} · ${l10n.profileDraftChanged(2)}',
      ),
      findsOneWidget,
    );
  });
}
