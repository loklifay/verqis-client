import 'dart:convert';

import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/patches/warp_exit_patch.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/traffic/checked_service.dart';
import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/settings/dns_providers.dart';
import 'package:verqis_client/features/settings/dns_records_section.dart';
import 'package:verqis_client/features/servers/provider_rules_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_status_chain.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../shared/widgets/hold.dart';
import '../../data/desktop/test_service.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';

Map<String, Object?> _server({required bool withResolver}) {
  final json = amneziaServerJson(name: 'Мой сервер');
  json['userName'] = 'root';
  json['password'] = 'secret';
  if (withResolver) {
    json['containers'] = [
      ...json['containers']! as List<Object?>,
      {'container': 'amnezia-dns', 'dns': <String, Object?>{}},
    ];
  }
  return json;
}

void main() {
  late InMemorySecureStore store;
  late InMemorySecureStore policyStore;
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late List<TrafficRule> providerRules;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    providerRules = const [];
    store = InMemorySecureStore();
    policyStore = InMemorySecureStore();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestStores(servers: store, trafficPolicy: policyStore).overrides,
        ...TestService(channel: channel).overrides,
        resolverClockProvider.overrideWithValue(() => Duration.zero),
        ruleSetsOfServerProvider.overrideWith(
          (ref, serverId) => Result.success(providerRules),
        ),
        currentNetworkProvider.overrideWith(
          (ref) async => (
            fingerprint: const NetworkFingerprint(
              transport: NetworkTransport.wifi,
              subnet: '192.168.0.0/24',
              gateway: '192.168.0.1',
            ),
            name: null,
            metered: false,
            routerMac: null,
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> seedServer(Server server) async {
    await store.save(<String, Object?>{
      StorageKeys.serversList: <Object?>[
        encodeServer(server, includeCredentials: true, includeLocalState: true),
      ],
      StorageKeys.defaultServerId: server.id,
    });
  }

  Future<void> seed({required bool withResolver}) async {
    await seedServer(
      decodeServer(
        id: 'server-1',
        json: _server(withResolver: withResolver),
      ),
    );
  }

  /// The server as it arrives by key: no credentials, the resolver by address.
  Future<void> seedFromKey() async {
    final json = amneziaServerJson(name: 'Мой сервер')
      ..['dns1'] = AmneziaDns.address;
    await seedServer(switch (importConfigFromText(jsonEncode(json))) {
      Success(:final value) => value.server,
      Failure(:final failure) => fail('expected a server, got $failure'),
    });
  }

  Future<void> pumpDns(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.dns);
    await tester.pumpAndSettle();
  }

  Finder chosen(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byWidgetPredicate(
      (widget) => widget is Semantics && (widget.properties.selected ?? false),
    ),
  );

  String fieldText(WidgetTester tester, String header) => tester
      .widget<TextField>(
        find.descendant(
          of: find.widgetWithText(AppTextField, header),
          matching: find.byType(TextField),
        ),
      )
      .controller!
      .text;

  Future<void> savePair(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(AppButton, l10n.dnsPairSave));
    await tester.pump();
    await tester.pump();
  }

  Finder switchIn(String title) => find.descendant(
    of: find.ancestor(of: find.text(title), matching: find.byType(AppListTile)),
    matching: find.byType(AppSwitch),
  );

  testWidgets('under a profile the section is made its own and given back', (
    tester,
  ) async {
    await container
        .read(profilesEnabledControllerProvider.notifier)
        .set(enabled: true);
    final created = await container
        .read(settingsProfilesControllerProvider.notifier)
        .create('Work');
    final id = (created as Success<SettingsProfile>).value.id;
    container.read(editedProfileIdProvider.notifier).edit(id);
    SettingsProfile? profile() =>
        container.read(settingsProfilesControllerProvider).value?.byId(id);
    await seed(withResolver: false);
    await pumpDns(tester);

    await tester.tap(switchIn(l10n.settingsProfileOwnSwitch));
    await tester.pumpAndSettle();

    expect(profile()?.owns(ProfileSection.dns), isTrue);

    await tester.tap(switchIn(l10n.settingsProfileOwnSwitch));
    await tester.pumpAndSettle();
    await tester.holdToConfirm(find.text(l10n.settingsProfileRevert));
    await tester.pumpAndSettle();

    expect(profile()?.owns(ProfileSection.dns), isFalse);
  });

  testWidgets('without a resolver the switch is there and says the server '
      'runs none', (tester) async {
    final semantics = tester.ensureSemantics();
    await seed(withResolver: false);
    await pumpDns(tester);

    expect(find.text(l10n.dnsUseOwnAbsent), findsOneWidget);
    expect(
      tester.getSemantics(find.text(l10n.dnsUseOwnAbsent)),
      isSemantics(
        label: l10n.dnsUseOwnAbsent,
        isButton: true,
        hasTapAction: true,
      ),
      reason: 'the line that leads to the install says so to the eye too',
    );
    semantics.dispose();

    await tester.tap(switchIn(l10n.dnsUseOwn));
    await tester.pumpAndSettle();

    expect(
      container.read(trafficPolicyControllerProvider).value?.useAmneziaDns,
      isFalse,
      reason: "the switch is everybody's, not this server's",
    );
  });

  testWidgets('with a resolver it answers until the switch is off', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await seed(withResolver: true);
    await pumpDns(tester);

    expect(find.text(l10n.dnsUseOwnPresent), findsOneWidget);
    expect(find.semantics.byHint(l10n.dnsOpenService), findsOne);
    semantics.dispose();
    expect(
      find.text(l10n.dnsInUseAmnezia),
      findsOneWidget,
      reason: "the address the key left does not beat the server's own",
    );

    await tester.tap(switchIn(l10n.dnsUseOwn));
    await tester.pumpAndSettle();

    expect(find.text(l10n.dnsInUseAmnezia), findsNothing);
    expect(container.read(activeServerProvider)?.dns1, '1.1.1.1');
  });

  testWidgets('a server that came by key sees the resolver the key names', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await seedFromKey();
    await pumpDns(tester);

    expect(find.text(l10n.dnsUseOwnPresent), findsOneWidget);
    expect(find.semantics.byHint(l10n.dnsOpenService), findsNothing);
    semantics.dispose();
    expect(tester.widget<AppSwitch>(switchIn(l10n.dnsUseOwn)).value, isTrue);
    expect(find.text(l10n.dnsInUseAmnezia), findsOneWidget);

    await tester.tap(switchIn(l10n.dnsUseOwn));
    await tester.pumpAndSettle();

    expect(find.text(l10n.dnsInUseAmnezia), findsNothing);
    expect(
      find.text(l10n.dnsUseOwnPresent),
      findsOneWidget,
      reason: 'the resolver is still on the server once nothing asks it',
    );
  });

  testWidgets('a resolver the key named can be taken off the server', (
    tester,
  ) async {
    final json = amneziaServerJson(name: 'Мой сервер')
      ..['dns1'] = '8.8.8.8'
      ..['dns2'] = '8.8.4.4';
    await seedServer(switch (importConfigFromText(jsonEncode(json))) {
      Success(:final value) => value.server,
      Failure(:final failure) => fail('expected a server, got $failure'),
    });
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setResolvers(primary: '9.9.9.9', secondary: null);
    await pumpDns(tester);

    expect(find.text('8.8.8.8'), findsOneWidget);
    expect(find.text(l10n.dnsInUseServer), findsOneWidget);

    await tester.tap(find.widgetWithText(AppButton, l10n.dnsInUseClear));
    await tester.pumpAndSettle();

    expect(container.read(activeServerProvider)?.dns1, isNull);
    expect(container.read(activeServerProvider)?.dns2, isNull);
    expect(find.text(l10n.dnsInUseSettings), findsOneWidget);
    // The field below carries the same address, so the card is asked by name.
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text(l10n.dnsInUseSettings),
          matching: find.byType(AppCard),
        ),
        matching: find.text('9.9.9.9'),
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(AppButton, l10n.dnsInUseClear), findsNothing);
  });

  group('a write the disk refuses', () {
    const refusal = StorageFailure(StorageFailureReason.writeFailed);

    /// Read before the toast runs out, which a settled pump would wait for.
    List<String> toasts() => [
      for (final toast in container.read(toastQueueProvider).visible)
        toast.title,
    ];

    testWidgets('keeps the address on the server until it can be taken off', (
      tester,
    ) async {
      final json = amneziaServerJson(name: 'Мой сервер')..['dns1'] = '8.8.8.8';
      await seedServer(switch (importConfigFromText(jsonEncode(json))) {
        Success(:final value) => value.server,
        Failure(:final failure) => fail('expected a server, got $failure'),
      });
      await pumpDns(tester);
      store.saveFailure = refusal;

      await tester.tap(find.widgetWithText(AppButton, l10n.dnsInUseClear));
      await tester.pump();
      await tester.pump();

      expect(container.read(activeServerProvider)?.dns1, '8.8.8.8');
      expect(toasts(), [l10n.failureStorageWriteFailed]);
      expect(find.widgetWithText(AppButton, l10n.dnsInUseClear), findsOne);

      store.saveFailure = null;
      await tester.tap(find.widgetWithText(AppButton, l10n.dnsInUseClear));
      await tester.pump();
      await tester.pump();

      expect(container.read(activeServerProvider)?.dns1, isNull);
      expect(toasts().last, l10n.dnsInUseCleared);
    });

    testWidgets('keeps a resolver rule until it can be removed', (
      tester,
    ) async {
      await seed(withResolver: false);
      const rule = ResolverRule(
        kind: RuleKind.domain,
        value: 'corp.example',
        resolver: '9.9.9.9',
      );
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .saveResolverRule(rule);
      await pumpDns(tester);
      policyStore.saveFailure = refusal;

      await tester.ensureVisible(find.byTooltip(l10n.commonDelete));
      await tester.pump();
      await tester.tap(find.byTooltip(l10n.commonDelete));
      await tester.pump();
      await tester.pump();

      List<ResolverRule> rules() =>
          container.read(trafficPolicyControllerProvider).value!.resolverRules;
      expect(rules(), hasLength(1));
      expect(toasts(), [l10n.failureStorageWriteFailed]);
      expect(find.text('corp.example'), findsOne);

      policyStore.saveFailure = null;
      await tester.tap(find.byTooltip(l10n.commonDelete));
      await tester.pump();
      await tester.pump();

      expect(rules(), isEmpty);
      expect(toasts().last, l10n.dnsResolverRuleRemoved);
    });

    testWidgets('keeps the typed pair to be saved again', (tester) async {
      await seed(withResolver: false);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setResolvers(primary: '9.9.9.9', secondary: '149.112.112.112');
      await pumpDns(tester);
      policyStore.saveFailure = refusal;

      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.dnsPrimary),
        '1.1.1.1',
      );
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.dnsSecondary),
        '1.0.0.1',
      );
      await tester.pumpAndSettle();
      await savePair(tester);

      TrafficPolicy policy() =>
          container.read(trafficPolicyControllerProvider).value!;
      expect(policy().primaryDns, '9.9.9.9');
      expect(policy().secondaryDns, '149.112.112.112');
      expect(toasts(), [l10n.failureStorageWriteFailed]);
      expect(find.text('1.1.1.1'), findsWidgets);
      expect(find.text('1.0.0.1'), findsWidgets);

      policyStore.saveFailure = null;
      await savePair(tester);

      expect(policy().primaryDns, '1.1.1.1');
      expect(policy().secondaryDns, '1.0.0.1');
    });
  });

  testWidgets('emptied fields hand the resolvers back to the defaults', (
    tester,
  ) async {
    await seed(withResolver: false);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setResolvers(primary: '9.9.9.9', secondary: '149.112.112.112');
    await pumpDns(tester);

    await tester.enterText(
      find.widgetWithText(AppTextField, l10n.dnsPrimary),
      '',
    );
    await tester.enterText(
      find.widgetWithText(AppTextField, l10n.dnsSecondary),
      '',
    );
    await tester.pumpAndSettle();
    await savePair(tester);
    await tester.pumpAndSettle();

    final policy = container.read(trafficPolicyControllerProvider).value!;
    expect(policy.primaryDns, isNull);
    expect(policy.secondaryDns, isNull);
  });

  testWidgets('the resolver of the server is named, not offered for removal', (
    tester,
  ) async {
    await seedFromKey();
    await pumpDns(tester);

    expect(find.text(l10n.dnsInUseAmnezia), findsOneWidget);
    expect(find.widgetWithText(AppButton, l10n.dnsInUseClear), findsNothing);
  });

  testWidgets('the chain reads from the device through the tunnel to the '
      'resolver in force', (tester) async {
    await seedServer(
      decodeServer(
        id: 'server-1',
        json: _server(withResolver: false)
          ..remove('dns1')
          ..remove('dns2'),
      ),
    );
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setResolvers(primary: '9.9.9.9', secondary: null);
    await pumpDns(tester);

    final chain = find.byType(AppStatusChain);
    for (final step in [l10n.dnsChainDevice, l10n.dnsChainTunnel, '9.9.9.9']) {
      expect(
        find.descendant(of: chain, matching: find.text(step)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: chain, matching: find.text(l10n.dnsInUseSettings)),
      findsOneWidget,
    );
  });

  group('a live session apart from the settings', () {
    Future<void> seedResolver(String primary) async {
      await seedServer(
        decodeServer(
          id: 'server-1',
          json: _server(withResolver: false)
            ..remove('dns1')
            ..remove('dns2'),
        ),
      );
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setResolvers(primary: primary, secondary: null);
    }

    Map<String, Object?> nextConfig() =>
        switch (container.read(activeTunnelConfigProvider)) {
          Success(:final value) => value,
          _ => fail('the server produced no tunnel config'),
        };

    Finder chainWith(String text) => find.ancestor(
      of: find.text(text),
      matching: find.byType(AppStatusChain),
    );

    testWidgets('the session that kept another resolver is shown as it runs, '
        'the settings as what comes next', (tester) async {
      await seedResolver('9.9.9.9');
      await pumpDns(tester);
      container.read(runningTunnelConfigProvider.notifier).started({
        ...nextConfig(),
        ConfigKeys.dns1: '1.1.1.1',
      });
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: chainWith(l10n.dnsInUseSession),
          matching: find.text('1.1.1.1'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: chainWith(l10n.dnsInUseNextTitle),
          matching: find.text('9.9.9.9'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a session the fallback moved to another server says so', (
      tester,
    ) async {
      await seedResolver('9.9.9.9');
      await pumpDns(tester);
      container.read(runningTunnelConfigProvider.notifier).started({
        ...nextConfig(),
        ConfigKeys.dns1: '8.8.8.8',
        ConfigKeys.sessionServerId: 'server-2',
      });
      await tester.pumpAndSettle();

      expect(find.text(l10n.dnsInUseSessionOtherServer), findsOneWidget);
    });

    testWidgets('a session carrying the settings is shown once', (
      tester,
    ) async {
      await seedResolver('9.9.9.9');
      await pumpDns(tester);
      container
          .read(runningTunnelConfigProvider.notifier)
          .started(nextConfig());
      await tester.pumpAndSettle();

      expect(find.byType(AppStatusChain), findsOneWidget);
      expect(find.text(l10n.dnsInUseNextTitle), findsNothing);
    });

    testWidgets('names held in the tunnel are said of the session only once '
        'it holds them', (tester) async {
      await seedResolver('9.9.9.9');
      await pumpDns(tester);
      container
          .read(runningTunnelConfigProvider.notifier)
          .started(nextConfig());
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setTunnelOnlyDns(enabled: true);
      await tester.pumpAndSettle();

      Finder held(String chain) => find.descendant(
        of: chainWith(chain),
        matching: find.text(l10n.dnsChainTunnelOnly),
      );
      expect(held(l10n.dnsInUseSession), findsNothing);
      expect(held(l10n.dnsInUseNextTitle), findsOneWidget);

      container
          .read(runningTunnelConfigProvider.notifier)
          .started(nextConfig());
      await tester.pumpAndSettle();

      expect(find.byType(AppStatusChain), findsOneWidget);
      expect(held(l10n.dnsInUseTitle), findsOneWidget);
    });

    testWidgets('with no session the resolver is said to answer later', (
      tester,
    ) async {
      await seedResolver('9.9.9.9');
      await pumpDns(tester);

      expect(chainWith(l10n.dnsInUseIdleTitle), findsOneWidget);
      expect(find.text(l10n.dnsInUseTitle), findsNothing);
    });

    testWidgets('a session raised past this window claims no resolver', (
      tester,
    ) async {
      await seedResolver('9.9.9.9');
      await pumpDns(tester);
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await tester.pump();

      expect(find.text(l10n.dnsInUseSessionUnread), findsOneWidget);
      expect(chainWith(l10n.dnsInUseNextTitle), findsOneWidget);
      expect(find.text(l10n.dnsInUseTitle), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('a session raised past this window shows the resolver its '
        'engine reports', (tester) async {
      await seedResolver('9.9.9.9');
      await pumpDns(tester);
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(
          resolver: (
            address: '1.1.1.1',
            transport: DnsTransport.plain,
            systemDns: false,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text(l10n.dnsInUseSessionUnread), findsNothing);
      expect(
        find.descendant(
          of: chainWith(l10n.dnsInUseSession),
          matching: find.text('1.1.1.1'),
        ),
        findsOneWidget,
      );
      expect(chainWith(l10n.dnsInUseNextTitle), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('a public resolver is taken whole, both addresses', (
    tester,
  ) async {
    await seed(withResolver: false);
    await pumpDns(tester);

    final quad9 = find.text('Quad9');
    await tester.ensureVisible(quad9);
    await tester.pumpAndSettle();
    await tester.tap(quad9);
    await tester.pumpAndSettle();
    expect(
      container.read(trafficPolicyControllerProvider).value?.primaryDns,
      isNull,
      reason: 'a preset fills the pair, the button stores it',
    );
    expect(chosen('Quad9'), findsOneWidget);
    await savePair(tester);
    await tester.pumpAndSettle();

    final policy = container.read(trafficPolicyControllerProvider).value!;
    expect(policy.primaryDns, '9.9.9.9');
    expect(policy.secondaryDns, '149.112.112.112');
    expect(fieldText(tester, l10n.dnsPrimary), '9.9.9.9');
    expect(fieldText(tester, l10n.dnsSecondary), '149.112.112.112');
    expect(chosen('Quad9'), findsOneWidget);
  });

  testWidgets('the pair in force shows its preset chosen, a half of it none', (
    tester,
  ) async {
    await seed(withResolver: false);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setResolvers(primary: '94.140.14.14', secondary: '94.140.15.15');
    await pumpDns(tester);

    expect(chosen('AdGuard'), findsOneWidget);
    expect(chosen('Cloudflare'), findsNothing);

    await tester.enterText(
      find.widgetWithText(AppTextField, l10n.dnsSecondary),
      '',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(chosen('AdGuard'), findsNothing);
  });

  testWidgets('measuring without a session says so instead of a time', (
    tester,
  ) async {
    await seed(withResolver: false);
    await pumpDns(tester);

    final measure = find.widgetWithText(AppButton, l10n.dnsMeasure);
    await tester.ensureVisible(measure);
    await tester.pumpAndSettle();
    await tester.tap(measure);
    await tester.pumpAndSettle();

    expect(find.text(l10n.dnsMeasureUnavailable), findsOneWidget);
  });

  testWidgets('a measured resolver shows its time, a quiet one says so', (
    tester,
  ) async {
    channel.resolverAnswer = true;
    await seed(withResolver: false);
    await pumpDns(tester);

    final measure = find.widgetWithText(AppButton, l10n.dnsMeasure);
    await tester.ensureVisible(measure);
    await tester.pumpAndSettle();
    await tester.tap(measure);
    await tester.pumpAndSettle();

    expect(channel.resolverQuestions, [
      '1.1.1.1',
      '9.9.9.9',
      '94.140.14.14',
      '8.8.8.8',
    ]);
    expect(
      find.descendant(
        of: find
            .ancestor(of: find.text('Cloudflare'), matching: find.byType(Row))
            .first,
        matching: find.text(l10n.dnsMeasureMs(0)),
      ),
      findsOneWidget,
      reason: 'the time stands on the title line of its preset',
    );
    expect(find.text(l10n.dnsMeasureMs(0)), findsNWidgets(4));

    channel.resolverAnswer = false;
    await tester.tap(measure);
    await tester.pumpAndSettle();
    expect(find.text(l10n.dnsMeasureSilent), findsNWidgets(4));
  });

  testWidgets('a resolver set by hand is measured beside the presets', (
    tester,
  ) async {
    channel.resolverAnswer = true;
    await seed(withResolver: false);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setResolvers(primary: '77.88.8.8', secondary: '77.88.8.1');
    await pumpDns(tester);

    expect(find.text(l10n.dnsOwnResolver), findsOneWidget);
    expect(find.text('77.88.8.8 · 77.88.8.1'), findsOneWidget);
    final measure = find.widgetWithText(AppButton, l10n.dnsMeasure);
    await tester.ensureVisible(measure);
    await tester.pumpAndSettle();
    await tester.tap(measure);
    await tester.pumpAndSettle();

    expect(channel.resolverQuestions.last, '77.88.8.8');
    expect(find.textContaining(l10n.dnsMeasureMs(0)), findsNWidgets(5));
  });

  testWidgets('a resolver set after the measurement is not called silent', (
    tester,
  ) async {
    channel.resolverAnswer = true;
    await seed(withResolver: false);
    await pumpDns(tester);
    final measure = find.widgetWithText(AppButton, l10n.dnsMeasure);
    await tester.ensureVisible(measure);
    await tester.pumpAndSettle();
    await tester.tap(measure);
    await tester.pumpAndSettle();

    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setResolvers(primary: '77.88.8.8');
    await tester.pumpAndSettle();

    expect(find.text(l10n.dnsOwnResolver), findsOneWidget);
    expect(find.text(l10n.dnsMeasureSilent), findsNothing);
    expect(find.text(l10n.dnsMeasureMs(0)), findsNWidgets(4));
  });

  testWidgets('a local resolver set by hand is not measured', (tester) async {
    channel.resolverAnswer = true;
    await seed(withResolver: false);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setResolvers(primary: '192.168.0.1');
    await pumpDns(tester);

    expect(find.text(l10n.dnsOwnResolver), findsNothing);
    final measure = find.widgetWithText(AppButton, l10n.dnsMeasure);
    await tester.ensureVisible(measure);
    await tester.pumpAndSettle();
    await tester.tap(measure);
    await tester.pumpAndSettle();

    expect(channel.resolverQuestions, hasLength(4));
  });

  testWidgets('names past the tunnel are asked on the network by default', (
    tester,
  ) async {
    await seed(withResolver: false);
    await pumpDns(tester);

    final switchFinder = switchIn(l10n.dnsLocalResolver);
    await tester.ensureVisible(switchFinder);
    await tester.pumpAndSettle();
    expect(tester.widget<AppSwitch>(switchFinder).value, isTrue);

    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    expect(
      container
          .read(trafficPolicyControllerProvider)
          .value
          ?.resolveBypassLocally,
      isFalse,
    );
  });

  testWidgets('the network\'s DNS is off until chosen and warns once on', (
    tester,
  ) async {
    await seed(withResolver: false);
    await pumpDns(tester);

    final switchFinder = switchIn(l10n.dnsSystemTitle);
    expect(tester.widget<AppSwitch>(switchFinder).value, isFalse);
    expect(find.text(l10n.dnsSystemWarning), findsNothing);

    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    expect(
      container.read(trafficPolicyControllerProvider).value?.systemDns,
      isTrue,
    );
    expect(find.text(l10n.dnsSystemWarning), findsOneWidget);
    expect(find.text(l10n.dnsInUseSystem), findsOneWidget);
  });

  testWidgets('the network\'s DNS warns of nothing on an XRay server', (
    tester,
  ) async {
    await seedServer(
      decodeServer(
        id: 'server-1',
        json: <String, Object?>{
          'description': 'Мой сервер',
          'hostName': '192.0.2.10',
          'defaultContainer': 'amnezia-xray',
          'containers': [
            {'container': 'amnezia-xray', 'xray': <String, Object?>{}},
          ],
        },
      ),
    );
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setSystemDns(enabled: true);
    await pumpDns(tester);

    expect(
      tester.widget<AppSwitch>(switchIn(l10n.dnsSystemTitle)).value,
      isTrue,
    );
    expect(find.text(l10n.dnsSystemWarning), findsNothing);
  });

  testWidgets('DNS only through the tunnel overrules asking on the network', (
    tester,
  ) async {
    await seed(withResolver: false);
    await pumpDns(tester);

    final tunnelOnly = switchIn(l10n.dnsTunnelOnly);
    await tester.ensureVisible(tunnelOnly);
    await tester.pumpAndSettle();
    expect(tester.widget<AppSwitch>(tunnelOnly).value, isFalse);

    await tester.tap(tunnelOnly);
    await tester.pumpAndSettle();

    final policy = container.read(trafficPolicyControllerProvider).value;
    expect(policy?.tunnelOnlyDns, isTrue);
    expect(policy?.resolveBypassLocally, isTrue);

    final local = switchIn(l10n.dnsLocalResolver);
    await tester.ensureVisible(local);
    await tester.pumpAndSettle();
    expect(tester.widget<AppSwitch>(local).value, isFalse);
    expect(tester.widget<AppSwitch>(local).onChanged, isNull);
    expect(find.text(l10n.dnsLocalResolverOverruled), findsOneWidget);
  });

  Future<void> openAdding(WidgetTester tester, String what) async {
    await tester.tap(find.byTooltip(l10n.commonAdd));
    await tester.pumpAndSettle();
    await tester.tap(find.text(what));
    await tester.pumpAndSettle();
  }

  group('the names answered here', () {
    List<DnsRecord> records() =>
        container.read(trafficPolicyControllerProvider).value!.dnsRecords;

    Future<void> write(
      WidgetTester tester, {
      String? name,
      String? ipv4,
      String? ipv6,
      required String button,
    }) async {
      for (final (header, text) in [
        (l10n.dnsRecordName, name),
        ('IPv4', ipv4),
        ('IPv6', ipv6),
      ]) {
        if (text == null) continue;
        await tester.enterText(find.widgetWithText(AppTextField, header), text);
      }
      await tester.tap(find.widgetWithText(AppButton, button));
      await tester.pumpAndSettle();
    }

    Future<void> keep(List<DnsRecord> records) async {
      final policies = container.read(trafficPolicyControllerProvider.notifier);
      for (final record in records) {
        await policies.saveDnsRecord(record);
      }
    }

    testWidgets('one is added, edited in place and switched off', (
      tester,
    ) async {
      await seed(withResolver: false);
      await pumpDns(tester);

      await openAdding(tester, l10n.dnsRecordAdd);
      await write(
        tester,
        name: 'API.stand.example',
        ipv4: '192.0.2.40',
        button: l10n.commonAdd,
      );

      expect(records(), const [
        DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40'),
      ]);
      expect(find.text(l10n.dnsRecordEmptyFamily('AAAA')), findsOne);

      await tester.ensureVisible(find.text('192.0.2.40'));
      await tester.tap(find.text('192.0.2.40'));
      await tester.pumpAndSettle();
      await write(tester, ipv6: '2001:db8::40', button: l10n.commonSave);

      expect(find.text('192.0.2.40 · 2001:db8::40'), findsOne);
      expect(find.text(l10n.dnsRecordEmptyFamily('AAAA')), findsNothing);

      await tester.tap(
        find.descendant(
          of: find.byType(DnsRecordsSection),
          matching: find.byType(AppSwitch),
        ),
      );
      await tester.pumpAndSettle();

      expect(records().single.enabled, isFalse);
      expect(records().single.ipv6, '2001:db8::40');
    });

    testWidgets('a name or an address that cannot be one says why', (
      tester,
    ) async {
      await seed(withResolver: false);
      await keep(const [
        DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40'),
      ]);
      await pumpDns(tester);
      await openAdding(tester, l10n.dnsRecordAdd);

      for (final (name, error) in [
        ('not a name', l10n.dnsRefusedInvalid),
        ('printer.local', l10n.dnsResolverRuleLocalMdns),
        ('site.onion', l10n.dnsRecordReserved),
        ('nas', l10n.dnsRecordShort),
        ('github.com', l10n.dnsRecordApplication),
        ('api.stand.example', l10n.dnsRecordDuplicate),
      ]) {
        await write(
          tester,
          name: name,
          ipv4: '192.0.2.41',
          button: l10n.commonAdd,
        );
        expect(find.text(error), findsOne, reason: name);
      }

      await write(
        tester,
        name: 'db.stand.example',
        ipv4: '',
        button: l10n.commonAdd,
      );
      expect(find.text(l10n.dnsRecordNeedsAddress), findsOne);
      await write(tester, ipv6: '192.0.2.41', button: l10n.commonAdd);
      expect(find.text(l10n.dnsRecordInvalidAddress('IPv6')), findsOne);
      expect(records(), hasLength(1));
    });

    testWidgets('a block of hosts is stored in one write, a name with an '
        'answer only once ticked', (tester) async {
      await seed(withResolver: false);
      await keep(const [
        DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40'),
      ]);
      await pumpDns(tester);
      final saves = policyStore.saves;
      Future<void> paste() async {
        await openAdding(tester, l10n.dnsHostsTitle);
        await tester.enterText(
          find.widgetWithText(AppTextField, l10n.dnsHostsField),
          '192.0.2.41 api.stand.example db.stand.example\n0.0.0.0 ads.example',
        );
        await tester.pumpAndSettle();
      }

      await paste();
      expect(find.text(l10n.dnsHostsAddress('ads.example')), findsOne);
      expect(find.text(l10n.dnsHostsConflict('192.0.2.40')), findsOne);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(policyStore.saves, saves);

      await paste();
      await tester.tap(find.text(l10n.dnsHostsConflict('192.0.2.40')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.dnsHostsApply(2)));
      await tester.pumpAndSettle();

      expect(policyStore.saves, saves + 1);
      expect(records(), const [
        DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.41'),
        DnsRecord(name: 'db.stand.example', ipv4: '192.0.2.41'),
      ]);
    });

    testWidgets('a removed one goes at once and comes back from the toast', (
      tester,
    ) async {
      const record = DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40');
      await seed(withResolver: false);
      await keep(const [record]);
      await pumpDns(tester);

      await tester.ensureVisible(find.byTooltip(l10n.commonDelete));
      await tester.tap(find.byTooltip(l10n.commonDelete));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(records(), isEmpty);
      expect(find.text(l10n.dnsRecordsEmpty), findsOne);

      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await tester.pumpAndSettle();

      expect(records(), const [record]);
    });

    testWidgets('the row names the rule it yields to and the one it outranks', (
      tester,
    ) async {
      await seed(withResolver: false);
      await keep(const [
        DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40'),
        DnsRecord(name: 'ads.example.net', ipv4: '192.0.2.60'),
      ]);
      final policies = container.read(trafficPolicyControllerProvider.notifier);
      await policies.saveResolverRule(
        const ResolverRule(
          kind: RuleKind.zone,
          value: 'stand.example',
          resolver: '9.9.9.9',
        ),
      );
      await policies.addRule(
        const TrafficRule(
          kind: RuleKind.zone,
          value: 'example.net',
          direction: RuleDirection.block,
        ),
      );
      await pumpDns(tester);

      expect(
        find.text(l10n.dnsRecordBeatsResolver('*.stand.example')),
        findsOne,
      );
      final refused = find.text(l10n.dnsRecordRefused('*.example.net'));
      expect(refused, findsNothing, reason: 'the rules are off');

      await policies.setRulesEnabled(enabled: true);
      await tester.pumpAndSettle();

      expect(refused, findsOne);
    });

    testWidgets('the row yields to a ban of the key and of the subscription', (
      tester,
    ) async {
      const ban = TrafficRule(
        kind: RuleKind.zone,
        value: 'example.net',
        direction: RuleDirection.block,
      );
      final server = decodeServer(
        id: 'server-1',
        json: _server(withResolver: false),
      );
      await seedServer(
        server.copyWith(
          containers: [
            for (final container in server.containers)
              container.copyWith(
                keyBoundRules: const KeyBoundRules(rules: [ban]),
              ),
          ],
        ),
      );
      await keep(const [
        DnsRecord(name: 'ads.example.net', ipv4: '192.0.2.60'),
        DnsRecord(name: 'ads.example.org', ipv4: '192.0.2.61'),
      ]);
      providerRules = const [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'example.org',
          direction: RuleDirection.block,
        ),
      ];
      await pumpDns(tester);

      expect(find.text(l10n.dnsRecordRefused('*.example.net')), findsOne);
      expect(find.text(l10n.dnsRecordRefused('*.example.org')), findsOne);
    });

    testWidgets('a connection that cannot answer with them says so', (
      tester,
    ) async {
      await seedServer(decodeServer(id: 'x', json: xrayIssuedServerJson()));
      await keep(const [
        DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40'),
      ]);
      await pumpDns(tester);

      expect(find.text(l10n.dnsRecordsIdleEngine), findsOne);
    });

    testWidgets('the streamer mode covers the profile they act under', (
      tester,
    ) async {
      await container
          .read(profilesEnabledControllerProvider.notifier)
          .set(enabled: true);
      final profiles = container.read(
        settingsProfilesControllerProvider.notifier,
      );
      final created = await profiles.create('Vault');
      final id = (created as Success<SettingsProfile>).value.id;
      await profiles.editProfile(
        id,
        (profile) => profile.copyWith(
          dns: const SessionDns(
            records: [DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40')],
          ),
        ),
      );
      container.read(editedProfileIdProvider.notifier).edit(id);
      await seed(withResolver: false);
      await pumpDns(tester);
      expect(find.text(l10n.dnsRecordsProfileNote('Vault')), findsOne);

      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setCategory(PrivacyCategory.groupNames, hidden: true);
      await privacy.setEnabled(enabled: true);
      await tester.pumpAndSettle();

      expect(find.textContaining('Vault'), findsNothing);
    });
  });

  group('the rules about which resolver answers', () {
    Future<void> addRule(
      WidgetTester tester,
      AppLocalizations l10n, {
      required String name,
      required String resolver,
    }) async {
      await openAdding(tester, l10n.dnsResolverRuleAdd);

      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.ruleValue),
        name,
      );
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.dnsResolverRuleResolverHint),
        resolver,
      );
      await tester.tap(find.widgetWithText(AppButton, l10n.commonAdd));
      await tester.pumpAndSettle();
    }

    testWidgets('a removed rule goes at once and comes back from the toast', (
      tester,
    ) async {
      await seed(withResolver: false);
      const rule = ResolverRule(
        kind: RuleKind.domain,
        value: 'corp.example',
        resolver: '9.9.9.9',
      );
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .saveResolverRule(rule);
      await pumpDns(tester);

      List<ResolverRule> rules() =>
          container.read(trafficPolicyControllerProvider).value!.resolverRules;
      await tester.ensureVisible(find.byTooltip(l10n.commonDelete));
      await tester.pump();
      await tester.tap(find.byTooltip(l10n.commonDelete));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(rules(), isEmpty);
      expect(find.text(l10n.dnsResolverRulesEmpty), findsOneWidget);
      expect(
        find.text('corp.example'),
        findsOneWidget,
        reason: 'the toast names the rule that went',
      );

      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await tester.pumpAndSettle();

      expect(rules(), [rule]);
      expect(find.text('corp.example'), findsOneWidget);
    });

    group('edited by a tap', () {
      const corp = ResolverRule(
        kind: RuleKind.zone,
        value: 'corp.example',
        resolver: '10.0.0.53',
        enabled: false,
      );
      const lab = ResolverRule(
        kind: RuleKind.zone,
        value: 'lab.example',
        resolver: '10.0.0.54',
      );

      Future<void> open(WidgetTester tester) async {
        await seed(withResolver: false);
        final policies = container.read(
          trafficPolicyControllerProvider.notifier,
        );
        await policies.saveResolverRule(corp);
        await policies.saveResolverRule(lab);
        await pumpDns(tester);
        await tester.ensureVisible(find.text('*.corp.example'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('*.corp.example'));
        await tester.pumpAndSettle();
        expect(find.text(l10n.dnsResolverRuleEdit), findsOneWidget);
      }

      List<(String, String, bool)> rules() => [
        for (final rule
            in container
                .read(trafficPolicyControllerProvider)
                .value!
                .resolverRules)
          (rule.value, rule.resolver, rule.enabled),
      ];

      Future<void> save(WidgetTester tester) async {
        await tester.tap(find.widgetWithText(AppButton, l10n.commonSave));
        await tester.pumpAndSettle();
      }

      testWidgets('keeps its place and its switch', (tester) async {
        await open(tester);

        await tester.tap(find.text(l10n.dnsResolverRuleNetwork));
        await tester.pumpAndSettle();
        await save(tester);

        expect(rules(), [
          ('corp.example', networkResolver, false),
          ('lab.example', '10.0.0.54', true),
        ]);
      });

      testWidgets('takes a new name but not that of another rule', (
        tester,
      ) async {
        await open(tester);
        final name = find.widgetWithText(AppTextField, l10n.ruleValue);

        await tester.enterText(name, 'lab.example');
        await save(tester);
        expect(find.text(l10n.dnsResolverRuleDuplicate), findsOne);
        expect(rules(), hasLength(2));

        await tester.enterText(name, 'office.example');
        await save(tester);
        expect(rules(), [
          ('office.example', '10.0.0.53', false),
          ('lab.example', '10.0.0.54', true),
        ]);
      });

      testWidgets('stays as it was when the sheet is closed', (tester) async {
        await open(tester);

        await tester.enterText(
          find.widgetWithText(AppTextField, l10n.ruleValue),
          'office.example',
        );
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();

        expect(find.text(l10n.dnsResolverRuleEdit), findsNothing);
        expect(rules().first, ('corp.example', '10.0.0.53', false));
      });
    });

    testWidgets('a rule reaches the policy', (tester) async {
      await seed(withResolver: false);
      await pumpDns(tester);

      await addRule(tester, l10n, name: 'corp.example', resolver: '10.0.0.53');

      final rules = container
          .read(trafficPolicyControllerProvider)
          .value!
          .resolverRules;
      expect(rules.single.value, 'corp.example');
      expect(rules.single.resolver, '10.0.0.53');
    });

    testWidgets('a local resolver sends its zone past the tunnel, a public '
        'one leaves the direction alone', (tester) async {
      await seedServer(decodeServer(id: 'x', json: xrayIssuedServerJson()));
      final policies = container.read(trafficPolicyControllerProvider.notifier);
      await policies.setRulesEnabled(enabled: true);
      await pumpDns(tester);

      await addRule(tester, l10n, name: 'corp.example', resolver: '10.0.0.53');
      await addRule(tester, l10n, name: 'far.example', resolver: '9.9.9.9');

      final pastTunnel = '10.0.0.53 · ${l10n.ruleDirectionBypass}';
      expect(find.text(pastTunnel), findsOneWidget);
      expect(find.text('9.9.9.9'), findsOneWidget);
      expect(
        container.read(trafficPolicyControllerProvider).value!.rules,
        isEmpty,
      );

      await policies.addRule(
        const TrafficRule(
          kind: RuleKind.zone,
          value: 'corp.example',
          direction: RuleDirection.tunnel,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(pastTunnel), findsNothing);
      expect(find.text('10.0.0.53'), findsOneWidget);
    });

    testWidgets('the local zone of this network asks its gateway', (
      tester,
    ) async {
      await seed(withResolver: false);
      await pumpDns(tester);

      await openAdding(tester, l10n.dnsResolverRuleAdd);
      await tester.tap(
        find.widgetWithText(AppButton, l10n.dnsResolverRuleLocalZone),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.dnsResolverRuleLocalNote), findsOne);
      await tester.tap(find.widgetWithText(AppButton, l10n.commonAdd));
      await tester.pumpAndSettle();

      final policy = container.read(trafficPolicyControllerProvider).value!;
      expect(policy.resolverRules.single.value, 'lan');
      expect(policy.resolverRules.single.resolver, '192.168.0.1');
    });

    testWidgets('the streamer mode covers a rule, its form and its removal', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await seed(withResolver: false);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .saveResolverRule(
            const ResolverRule(
              kind: RuleKind.domain,
              value: 'corp.example',
              resolver: '10.0.0.53',
            ),
          );
      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await pumpDns(tester);
      void expectCovered() {
        for (final secret in ['corp.example', '10.0.0.53']) {
          expect(find.textContaining(secret), findsNothing);
          expect(find.bySemanticsLabel(RegExp(secret)), findsNothing);
        }
      }

      expectCovered();
      final name = find.text(PrivateText.dotsFor('corp.example'));
      await tester.ensureVisible(name);
      await tester.pumpAndSettle();
      await tester.tap(name);
      // Dots under the press wait out a double tap, which reveals them.
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.text(l10n.dnsResolverRuleEdit), findsOneWidget);
      for (final field in [l10n.ruleValue, l10n.dnsResolverRuleResolverHint]) {
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: find.widgetWithText(AppTextField, field),
                  matching: find.byType(EditableText),
                ),
              )
              .obscureText,
          isTrue,
        );
      }
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip(l10n.commonDelete));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.dnsResolverRuleRemoved), findsOneWidget);
      expectCovered();
      semantics.dispose();
      await tester.pumpAndSettle();
    });

    testWidgets('a zone asks whichever network is connected', (tester) async {
      await seed(withResolver: false);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setRulesEnabled(enabled: true);
      await pumpDns(tester);

      await openAdding(tester, l10n.dnsResolverRuleAdd);
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.ruleValue),
        'corp.example',
      );
      await tester.tap(find.text(l10n.dnsResolverRuleNetwork));
      await tester.pumpAndSettle();
      expect(find.text(l10n.dnsResolverRuleResolverHint), findsNothing);
      await tester.tap(find.widgetWithText(AppButton, l10n.commonAdd));
      await tester.pumpAndSettle();

      final policy = container.read(trafficPolicyControllerProvider).value!;
      expect(policy.resolverRules.single.asksNetwork, isTrue);
      expect(
        find.text(
          '${l10n.dnsResolverRuleNetwork} · ${l10n.ruleDirectionBypass}',
        ),
        findsOneWidget,
      );
      expect(find.text(l10n.dnsResolverRulesIdle), findsNothing);
    });

    testWidgets('a zone under .local is left to mDNS', (tester) async {
      await seed(withResolver: false);
      await pumpDns(tester);

      await addRule(tester, l10n, name: 'printer.local', resolver: '10.0.0.53');

      expect(find.text(l10n.dnsResolverRuleLocalMdns), findsOne);
      expect(
        container.read(trafficPolicyControllerProvider).value!.resolverRules,
        isEmpty,
      );
    });

    testWidgets('a resolver that is not an address is refused', (tester) async {
      await seed(withResolver: false);
      await pumpDns(tester);

      await addRule(
        tester,
        l10n,
        name: 'corp.example',
        resolver: 'dns.corp.example',
      );

      expect(find.text(l10n.dnsResolverRuleInvalidResolver), findsOne);
      expect(
        container.read(trafficPolicyControllerProvider).value!.resolverRules,
        isEmpty,
      );
    });

    testWidgets('a second rule about one name is refused', (tester) async {
      await seed(withResolver: false);
      await pumpDns(tester);

      await addRule(tester, l10n, name: 'corp.example', resolver: '10.0.0.53');
      await addRule(tester, l10n, name: 'corp.example', resolver: '9.9.9.9');

      expect(find.text(l10n.dnsResolverRuleDuplicate), findsOne);
      expect(
        container
            .read(trafficPolicyControllerProvider)
            .value!
            .resolverRules
            .single
            .resolver,
        '10.0.0.53',
      );
    });
  });

  group('how the resolvers are asked', () {
    Future<void> choose(WidgetTester tester, String title) async {
      final row = find.text(title);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    testWidgets('every choice is in sight, the chosen one explained', (
      tester,
    ) async {
      await seed(withResolver: false);
      await pumpDns(tester);

      for (final caption in [
        l10n.dnsTransportPlainCaption,
        l10n.dnsTransportTlsCaption,
        l10n.dnsTransportHttpsCaption,
        l10n.dnsTransportQuicCaption,
      ]) {
        expect(find.text(caption), findsOneWidget);
      }
      expect(find.text(l10n.dnsTransportPlainMessage), findsOneWidget);
      expect(find.text(l10n.dnsTransportHttpsMessage), findsNothing);

      await choose(tester, l10n.dnsTransportHttps);

      expect(find.text(l10n.dnsTransportHttpsMessage), findsOneWidget);
      expect(find.text(l10n.dnsTransportPlainMessage), findsNothing);
    });

    testWidgets('the choice reaches the policy', (tester) async {
      await seed(withResolver: false);
      await pumpDns(tester);

      await choose(tester, l10n.dnsTransportHttps);

      expect(
        container.read(trafficPolicyControllerProvider).value?.dnsTransport,
        DnsTransport.https,
      );
    });

    testWidgets('the screen says where the queries then go', (tester) async {
      await seed(withResolver: false);
      await pumpDns(tester);

      await choose(tester, l10n.dnsTransportHttps);

      expect(find.text(l10n.dnsTransportThroughTheTunnel), findsOne);
    });

    testWidgets('a resolver no certificate could name is said out loud', (
      tester,
    ) async {
      await seedFromKey();
      await pumpDns(tester);

      await choose(tester, l10n.dnsTransportTls);

      expect(find.text(l10n.dnsTransportPrivateResolver), findsOne);
    });

    Future<void> seedWarp({required bool exit}) async {
      final server = decodeServer(
        id: 'server-1',
        json: _server(withResolver: false),
      );
      final tunnel = server.containers.single;
      await seedServer(
        exit
            ? server.withContainer(
                tunnel.withPatch(
                  ServerPatchId.warpExit,
                  WarpExitPatch.encodeServices({CheckedService.claude}),
                ),
              )
            : server,
      );
    }

    testWidgets('names a WARP exit catches are said to go in plain DNS', (
      tester,
    ) async {
      await seedWarp(exit: true);
      await pumpDns(tester);

      expect(find.text(l10n.dnsTransportWarpPlain), findsNothing);
      await choose(tester, l10n.dnsTransportHttps);

      expect(find.text(l10n.dnsTransportWarpPlain), findsOne);
    });

    testWidgets('a server without a WARP exit says nothing of it', (
      tester,
    ) async {
      await seedWarp(exit: false);
      await pumpDns(tester);

      await choose(tester, l10n.dnsTransportHttps);

      expect(find.text(l10n.dnsTransportWarpPlain), findsNothing);
    });
  });
}
