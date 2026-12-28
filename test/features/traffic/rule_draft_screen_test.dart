import 'dart:async';

import 'package:verqis_client/features/traffic/rule_list_providers.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_repository.dart';
import 'package:verqis_client/data/traffic/rule_translation.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/live_answer.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/local_session.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/settings/privacy.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/rule_draft.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/traffic/rule_draft_screen.dart';
import 'package:verqis_client/features/traffic/sites_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late InMemorySecureStore policyStore;
  late InMemorySecureStore profileStore;
  late ProviderContainer container;

  const work = RuleGroup(id: 'work', name: 'Work');
  const zone = TrafficRule(
    kind: RuleKind.zone,
    value: 'example.ru',
    direction: RuleDirection.bypass,
  );
  final filed = const TrafficRule(
    kind: RuleKind.zone,
    value: 'shop.example.ru',
    direction: RuleDirection.block,
  ).copyWith(groupId: work.id);

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    policyStore = InMemorySecureStore(
      entries: <String, Object?>{
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            rulesEnabled: true,
            groups: const [work],
            rules: [zone, filed],
            favorites: const ['www.shop.example.ru'],
          ),
        ),
      },
    );
    profileStore = InMemorySecureStore();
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
          trafficPolicy: policyStore,
          settingsProfiles: profileStore,
        ).overrides,
        onDesktopHostProvider.overrideWithValue(false),
        nameRoutingProvider.overrideWithValue(true),
        ruleCircumstancesProvider.overrideWithValue((
          protocol: VpnProtocol.awg,
          onDesktop: true,
          routesNames: true,
          flowConditions: true,
          systemDns: false,
          keepsRuleLists: true,
          matchesCategories: true,
          tablesMissing: false,
          sets: null,
        )),
        ruleListIndexProvider.overrideWith(
          (ref, digest) async =>
              const RuleListIndex(names: {}, zones: {'listed.example'}),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  TrafficPolicy policy() =>
      container.read(trafficPolicyControllerProvider).value ??
      TrafficPolicy.empty;

  Future<void> open(
    WidgetTester tester,
    RuleEdit edit, {
    String? profileId,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.siteSplitTunneling);
    await tester.pumpAndSettle();
    unawaited(
      container
          .read(routerProvider)
          .push(
            AppRoutes.ruleDraft,
            extra: (edit: edit, target: (profileId: profileId)),
          ),
    );
    await tester.pumpAndSettle();
  }

  Finder private(String text) => find.byWidgetPredicate(
    (widget) =>
        widget is PrivateText &&
        widget.value == text &&
        widget.category == PrivacyCategory.rules,
  );

  testWidgets('a favorite is shown where it goes before and after', (
    tester,
  ) async {
    await open(tester, const GroupRemoval('work'));

    expect(private('www.shop.example.ru'), findsOneWidget);
    expect(
      private(
        l10n.ruleDraftBefore(
          '${l10n.ruleDirectionBlock} · ${l10n.ruleKindZone} '
          'shop.example.ru',
        ),
      ),
      findsOneWidget,
    );
    expect(
      private(
        l10n.ruleDraftAfter(
          '${l10n.ruleDirectionBypass} · ${l10n.ruleKindZone} example.ru',
        ),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.ruleDraftPreliminary), findsOneWidget);
    expect(find.text('${l10n.providerRulesRemoved} · 1'), findsOneWidget);
  });

  testWidgets('a favorite a list decides names the entry and the category, '
      'not the file', (tester) async {
    const public = RuleGroup(id: 'public', name: 'Public');
    final digest = 'a' * 64;
    final policies = container.read(trafficPolicyControllerProvider.notifier);
    await policies.importRules(
      [
        TrafficRule(
          kind: RuleKind.list,
          value: digest,
          direction: RuleDirection.bypass,
        ),
      ],
      replace: false,
      into: public,
    );
    await policies.editFavorites((_) => ['www.listed.example']);

    await open(tester, const GroupRemoval('public'));

    expect(
      private(
        l10n.ruleDraftBefore(
          '${l10n.ruleDirectionBypass} · ${l10n.ruleKindZone} '
          'listed.example · Public',
        ),
      ),
      findsOneWidget,
    );
    expect(
      private(
        l10n.ruleDraftAfter(
          '${l10n.ruleDirectionTunnel} · ${l10n.ruleDraftByDefault}',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the draft names the edit it holds', (tester) async {
    await open(tester, const GroupRemoval('work'));
    expect(private(l10n.ruleDraftGroupRemove('Work')), findsOneWidget);
  });

  testWidgets('an import draft names how many rules arrive and how', (
    tester,
  ) async {
    await open(
      tester,
      const RuleImport([
        TrafficRule(
          kind: RuleKind.zone,
          value: 'example.com',
          direction: RuleDirection.bypass,
        ),
      ], replace: true),
    );
    expect(private(l10n.ruleDraftImportReplace(1)), findsOneWidget);
  });

  testWidgets('a redirection says what stops acting in the new direction and '
      'what is off', (tester) async {
    final quic = TrafficRule(
      kind: RuleKind.zone,
      value: 'example.net',
      direction: RuleDirection.block,
      flow: FlowCondition.of(
        network: RuleNetwork.udp,
        ports: const [PortRange.single(443)],
      ),
    );
    final policies = container.read(trafficPolicyControllerProvider.notifier);
    await policies.importRules([quic], replace: false);
    await policies.toggleGroup(work.id, enabled: false);

    await open(tester, RuleRedirect({quic, zone, filed}, RuleDirection.tunnel));

    final was = l10n.providerRulesWas(l10n.ruleDirectionBlock);
    expect(
      private(l10n.ruleDraftRedirect(3, l10n.ruleDirectionTunnel)),
      findsOneWidget,
    );
    expect(find.text('$was\n${l10n.ruleUnsupportedFlow}'), findsOneWidget);
    expect(find.text('${l10n.ruleDraftDormant} · 1'), findsOneWidget);
    expect(find.text(was), findsOneWidget);
  });

  testWidgets('cancelling a draft writes nothing', (tester) async {
    await open(tester, const GroupRemoval('work'));

    await tester.tap(find.widgetWithText(AppButton, l10n.commonCancel));
    await tester.pumpAndSettle();

    expect(find.byType(RuleDraftScreen), findsNothing);
    expect(policyStore.saves, 0);
    expect(policy().groups, [work]);
  });

  testWidgets('applying a draft is one write', (tester) async {
    await open(
      tester,
      const RuleImport([
        TrafficRule(
          kind: RuleKind.zone,
          value: 'example.com',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.ip,
          value: '198.51.100.0/24',
          direction: RuleDirection.bypass,
        ),
      ], replace: true),
    );

    await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
    await tester.pumpAndSettle();

    expect(find.byType(RuleDraftScreen), findsNothing);
    expect(policyStore.saves, 1);
    expect(policy().rules.map((rule) => rule.value), [
      'example.com',
      '198.51.100.0/24',
    ]);
  });

  testWidgets('a favorite added on the draft is checked at once', (
    tester,
  ) async {
    await open(tester, const GroupRemoval('work'));

    await tester.enterText(find.byType(TextField), 'not a name');
    await tester.tap(find.byTooltip(l10n.commonAdd));
    await tester.pumpAndSettle();
    expect(find.text(l10n.ruleDraftFavoriteInvalid), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Mail.Example.RU');
    await tester.tap(find.byTooltip(l10n.commonAdd));
    await tester.pumpAndSettle();

    expect(policy().favorites, ['www.shop.example.ru', 'mail.example.ru']);
    expect(private('mail.example.ru'), findsOneWidget);
    expect(policy().groups, [work], reason: 'the draft itself was written');
  });

  group('with a session up', () {
    Future<void> connected(WidgetTester tester, {required bool takes}) async {
      await container
          .read(serversControllerProvider.notifier)
          .activate(localSessionId);
      channel.reconfigureAnswer = takes;
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
    }

    Future<void> disconnect(WidgetTester tester) async {
      await container
          .read(connectionFallbackControllerProvider.notifier)
          .disconnect();
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    }

    testWidgets('a draft the session refuses writes nothing', (tester) async {
      await open(tester, const GroupRemoval('work'));
      await connected(tester, takes: false);

      await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
      await tester.pumpAndSettle();

      expect(channel.reconfiguredWith, hasLength(1));
      expect(policyStore.saves, 0);
      expect(policy().groups, [work]);
      expect(find.text(l10n.ruleDraftRefused), findsOneWidget);
      expect(find.byType(RuleDraftScreen), findsOneWidget);
      await disconnect(tester);
    });

    testWidgets('neither answer is taken while the session is asked', (
      tester,
    ) async {
      await open(tester, const GroupRemoval('work'));
      await connected(tester, takes: false);
      final held = channel.reconfigureHeld = Completer<bool>();

      await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
      await tester.pump();
      final answers = tester
          .widgetList<AppButton>(find.byType(AppButton))
          .where(
            (button) =>
                [l10n.commonCancel, l10n.commonApply].contains(button.label),
          );
      expect([for (final button in answers) button.onPressed], [null, null]);

      held.complete(false);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AppButton>(
              find.widgetWithText(AppButton, l10n.ruleDraftSaveForReconnect),
            )
            .onPressed,
        isNotNull,
      );
      await disconnect(tester);
    });

    testWidgets('a refused draft says what it waits for', (tester) async {
      await open(tester, const GroupRemoval('work'));
      await connected(tester, takes: false);
      channel.reconfigureWaitsFor = LiveWait.rulesSwitch;

      await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
      await tester.pumpAndSettle();

      expect(find.text(l10n.liveWaitRulesSwitch), findsOneWidget);
      await disconnect(tester);
    });

    testWidgets('a refused draft saved for the reconnect is written once '
        'and not offered again', (tester) async {
      await open(tester, const GroupRemoval('work'));
      await connected(tester, takes: false);
      await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
      await tester.pumpAndSettle();

      await tester.tap(
        find.widgetWithText(AppButton, l10n.ruleDraftSaveForReconnect),
      );
      await tester.pumpAndSettle();

      expect(policyStore.saves, 1);
      expect(policy().groups, isEmpty);
      expect(find.byType(RuleDraftScreen), findsNothing);
      expect(channel.reconfiguredWith, hasLength(1));
      await disconnect(tester);
    });

    testWidgets('a refused draft cancelled writes nothing', (tester) async {
      await open(tester, const GroupRemoval('work'));
      await connected(tester, takes: false);
      await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(AppButton, l10n.commonCancel));
      await tester.pumpAndSettle();

      expect(find.byType(RuleDraftScreen), findsNothing);
      expect(policyStore.saves, 0);
      await disconnect(tester);
    });

    testWidgets('a draft the session takes is written once and is what the '
        'session carries', (tester) async {
      await open(tester, const GroupRemoval('work'));
      await connected(tester, takes: true);

      await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
      await tester.pumpAndSettle();

      expect(find.byType(RuleDraftScreen), findsNothing);
      expect(policyStore.saves, 1);
      expect(policy().groups, isEmpty);
      expect(channel.reconfiguredWith, hasLength(1));
      final active = container.read(activeTunnelConfigProvider);
      expect(
        container.read(
          runningTunnelConfigProvider,
        )?[ConfigKeys.sessionConfigDigest],
        switch (active) {
          Success(:final value) => value[ConfigKeys.sessionConfigDigest],
          _ => isNull,
        },
      );
      expect(container.read(tunnelConfigDriftProvider), isFalse);
      await disconnect(tester);
    });

    group('and rules of a profile', () {
      Future<void> profiled({required bool onSession}) async {
        await SettingsProfilesRepository(profileStore).update(
          (_) => SettingsProfiles(
            profiles: [
              SettingsProfile(
                id: 'p1',
                name: 'Abroad',
                rules: SessionRules(
                  rulesEnabled: true,
                  groups: const [work],
                  rules: [zone, filed],
                ),
              ),
            ],
            servers: {if (onSession) localSessionId: 'p1'},
          ),
        );
      }

      testWidgets("the session is offered the draft of its own server's "
          'profile', (tester) async {
        await profiled(onSession: true);
        await open(tester, const GroupRemoval('work'), profileId: 'p1');
        await connected(tester, takes: true);

        await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
        await tester.pumpAndSettle();

        expect(
          '${channel.reconfiguredWith.single[SplitTunnelKeys.domainRules]}',
          allOf(contains('example.ru'), isNot(contains('shop.example.ru'))),
        );
        expect(policyStore.saves, 0);
        expect(profileStore.saves, 2);
        expect(container.read(tunnelConfigDriftProvider), isFalse);
        await disconnect(tester);
      });

      testWidgets('a draft of a profile the session is not under never '
          'reaches it', (tester) async {
        await profiled(onSession: false);
        await open(
          tester,
          const RuleImport([
            TrafficRule(
              kind: RuleKind.zone,
              value: 'example.com',
              direction: RuleDirection.bypass,
            ),
          ], replace: true),
          profileId: 'p1',
        );
        await connected(tester, takes: true);

        await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
        await tester.pumpAndSettle();

        expect(channel.reconfiguredWith, isEmpty);
        expect(profileStore.saves, 2);
        await disconnect(tester);
      });
    });
  });
}
