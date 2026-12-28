import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/managed_rules_codec.dart';
import 'package:verqis_client/data/config/port_range_codec.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/managed_rules_dns.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/install/patches/outbound_address_patch.dart';
import 'package:verqis_client/data/install/exit_ban.dart';
import 'package:verqis_client/data/install/patches/warp_exit_patch.dart';
import 'package:verqis_client/domain/server/exit_ban.dart';
import 'package:verqis_client/data/install/patches/port_forwarding_patch.dart';
import 'package:verqis_client/data/install/patches/port_range_patch.dart';
import 'package:verqis_client/data/install/patches/tor_onion_patch.dart';
import 'package:verqis_client/data/install/port_reachability.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/traffic/managed_rules.dart';
import 'package:verqis_client/domain/traffic/checked_service.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/servers/port_forwarding_screen.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/l10n/failure_message.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/shared/widgets/app_chip_field.dart';
import 'package:verqis_client/app/provider_retry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

const String _container = 'amnezia-awg';

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late FakeSshSession session;
  late ProviderContainer container;
  late PortReachability reachability;
  AppFailure? connectFailure;
  Future<void>? connectHeld;
  late List<(String, int)> knocks;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    session = FakeSshSession();
    reachability = PortReachability.open;
    connectFailure = null;
    connectHeld = null;
    knocks = <(String, int)>[];
    // A machine that can take both patches, so the rows are about the state.
    session
      ..answer('command -v systemctl', stdout: '/usr/bin/systemctl\n')
      ..answer('-C dockerd', stdout: '/usr/bin/dockerd -H fd://\n')
      ..answer('ip -6 route show default', stdout: 'default via fe80::1\n')
      ..answer('ip -6 addr show scope global', stdout: 'inet6 2a01::1/64\n')
      ..answer('command -v ip6tables', stdout: '/sbin/ip6tables\n')
      ..containerFiles[PatchEntrypoint.script] = '#!/bin/bash\ntail -f\n';

    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      retry: appProviderRetry,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store).overrides,
        portProbeProvider.overrideWithValue((host, port) async {
          knocks.add((host, port));
          return reachability;
        }),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          checkHostKey,
        }) async {
          await connectHeld;
          final failure = connectFailure;
          if (failure != null) throw failure;
          return session;
        }),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  /// The probe talks to a fake over the real event loop, so frames get real turns.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    await tester.pump();
  }

  Future<Server> addServer({
    bool withCredentials = true,
    bool withSpare = false,
    Map<ServerPatchId, Map<String, Object?>> patches = const {},
  }) async {
    final decoded = decodeServer(id: 'server-1', json: amneziaServerJson());
    final server = Server(
      id: decoded.id,
      name: decoded.name,
      hostName: decoded.hostName,
      containers: [
        for (final entry in decoded.containers)
          ContainerConfig(
            containerName: entry.containerName,
            protocolConfig: entry.protocolConfig,
            patches: patches,
          ),
        if (withSpare)
          ContainerConfig(
            containerName: 'verqis-awg-alt',
            protocolConfig: decoded.containers.first.protocolConfig,
          ),
      ],
      defaultContainerName: decoded.defaultContainerName,
      credentials: withCredentials
          ? const ServerCredentials(userName: 'root', secretData: 'secret')
          : null,
    );
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(server);
    return server;
  }

  Future<void> openPatches(WidgetTester tester) async {
    container.read(routerProvider).go('${AppRoutes.patches}?id=server-1');
    await settle(tester);
  }

  testWidgets('an imported server says why there is nothing to patch', (
    tester,
  ) async {
    await addServer(withCredentials: false);
    await pumpApp(tester);
    await openPatches(tester);

    expect(find.text(l10n.serverPatchesNeedAccess), findsOneWidget);
    expect(find.byType(AppSwitchTile), findsNothing);
  });

  testWidgets('the list comes from the registry, with the state of each', (
    tester,
  ) async {
    await addServer();
    await pumpApp(tester);
    await openPatches(tester);

    expect(find.text(l10n.patchIpv6Title), findsOneWidget);
    expect(find.text(l10n.screenPortForwarding), findsOneWidget);
    expect(
      find.textContaining(l10n.serverPatchStateAbsent),
      findsAtLeastNWidgets(1),
    );
    expect(find.byType(AppSwitchTile), findsWidgets);
    for (final row in tester.widgetList<AppSwitchTile>(
      find.byType(AppSwitchTile),
    )) {
      expect(row.icon, isNotNull, reason: row.title);
    }
    expect(find.byType(AppListTile), findsWidgets);
    for (final row in tester.widgetList<AppListTile>(
      find.byType(AppListTile),
    )) {
      expect(row.icon, isNotNull, reason: row.title);
    }
  });

  testWidgets('two entrances are told apart in the list and on a page', (
    tester,
  ) async {
    final main = '${l10n.serverProtocolAwg} · ${l10n.serverEntrancePrimary}';
    final spare = '${l10n.serverProtocolAwg} · ${l10n.serverEntranceSpare}';
    await addServer(withSpare: true);
    await pumpApp(tester);
    await openPatches(tester);

    expect(find.text(main), findsOneWidget);
    expect(find.text(spare), findsOneWidget);

    for (final route in [
      AppRoutes.exitBan,
      AppRoutes.warpExit,
      AppRoutes.portRange,
      AppRoutes.outboundAddress,
      AppRoutes.portForwarding,
      AppRoutes.multihop,
      AppRoutes.managedRules,
    ]) {
      container
          .read(routerProvider)
          .go('$route?id=server-1&container=verqis-awg-alt');
      await settle(tester);

      expect(find.text(spare), findsOneWidget, reason: route);
    }
  });

  testWidgets('what the server says wins over what the record remembers', (
    tester,
  ) async {
    // The record says the patch is on, the server has no such address.
    await addServer(patches: {ServerPatchId.ipv6: const {}});
    await pumpApp(tester);
    await openPatches(tester);

    // Once on the row and once in the stage's status.
    expect(find.textContaining(l10n.serverPatchMismatch), findsNWidgets(2));
    expect(find.text(l10n.serverPatchesStage), findsOneWidget);
  });

  testWidgets('applying asks first and says what it will cost', (tester) async {
    await addServer();
    await pumpApp(tester);
    await openPatches(tester);

    await tester.tap(find.byType(AppSwitch).first);
    await settle(tester);

    expect(
      find.textContaining(l10n.serverPatchNoticeDockerRestart),
      findsOneWidget,
    );
    expect(find.textContaining(l10n.patchIpv6Warning), findsOneWidget);

    await tester.tap(find.widgetWithText(AppButton, l10n.serverPatchApply));
    await settle(tester);

    expect(find.text(l10n.serverPatchApplied), findsOneWidget);
    expect(
      session.containerFiles[PatchEntrypoint.script],
      contains(PatchEntrypoint.marker),
    );
  });

  testWidgets('a server that cannot be reached is not a server saying no', (
    tester,
  ) async {
    connectFailure = const SshFailure(SshFailureReason.unreachable);
    await addServer();
    await pumpApp(tester);
    await openPatches(tester);

    expect(find.textContaining(l10n.serverPatchStateAbsent), findsNothing);
    expect(find.text(l10n.serverPatchStateChecking), findsNothing);
    expect(
      find.text(const SshFailure(SshFailureReason.unreachable).localized(l10n)),
      findsOneWidget,
    );

    // Leaving the screen disposes the provider and its Riverpod retry timer.
    container.read(routerProvider).go(AppRoutes.servers);
    await settle(tester);
  });

  testWidgets('a patch the machine cannot take says why under itself when '
      'pressed', (tester) async {
    final semantics = tester.ensureSemantics();
    session = FakeSshSession()
      ..answer('command -v systemctl', stdout: '')
      ..containerFiles[PatchEntrypoint.script] = '#!/bin/bash\n';
    await addServer();
    await pumpApp(tester);
    await openPatches(tester);

    expect(find.text(l10n.patchIpv6Title), findsOneWidget);
    expect(find.textContaining(l10n.serverPatchUnavailable), findsWidgets);
    expect(find.textContaining(l10n.failurePatchSystemdMissing), findsNothing);

    await tester.tap(find.text(l10n.patchIpv6Title));
    await settle(tester);

    expect(find.text(l10n.failurePatchSystemdMissing), findsOneWidget);
    expect(find.byType(AppDialog), findsNothing);
    expect(
      tester.getSemantics(find.text(l10n.patchIpv6Title)).label,
      contains(l10n.failurePatchSystemdMissing),
    );
    semantics.dispose();

    await tester.tap(find.text(l10n.patchIpv6Title));
    await settle(tester);

    expect(find.text(l10n.failurePatchSystemdMissing), findsNothing);
  });

  group('forwarding rules', () {
    Future<void> openForwarding(WidgetTester tester) async {
      container
          .read(routerProvider)
          .go('${AppRoutes.portForwarding}?id=server-1&container=$_container');
      await settle(tester);
    }

    Future<void> addRule(
      WidgetTester tester,
      String ports, {
      String? protocol,
    }) async {
      await tester.tap(find.byTooltip(l10n.portForwardingAdd));
      await settle(tester);
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.portForwardingPorts),
        ports,
      );
      if (protocol != null) {
        await tester.tap(find.text(protocol));
        await settle(tester);
      }
      await tester.tap(find.widgetWithText(AppButton, l10n.commonAdd));
      await settle(tester);
    }

    testWidgets('an empty list says so, and the firewall line is there', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);

      expect(find.text(l10n.portForwardingEmpty), findsOneWidget);
      await tester.tap(find.text(l10n.portForwardingHint));
      await settle(tester);
      expect(find.text(l10n.serverFirewallNotice), findsOneWidget);
    });

    testWidgets('a rule is added, applied and listed', (tester) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);

      await addRule(tester, '51413');

      expect(find.text(l10n.portForwardingSaved), findsOneWidget);
      expect(find.byType(AppListTile), findsAtLeastNWidgets(1));
      expect(
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.portForwarding,
        )],
        contains(PortForwardingPatch.tag),
      );
    });

    testWidgets('the first rule of a server says what it costs beside the '
        'button that adds it', (tester) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);

      await tester.tap(find.byTooltip(l10n.portForwardingAdd));
      await settle(tester);

      expect(
        find.textContaining(l10n.patchPortForwardingWarning),
        findsOneWidget,
      );
      expect(
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.portForwarding,
        )],
        isNull,
      );
    });

    Finder checkButton(String tooltip) => find.byWidgetPredicate(
      (widget) => widget is AppGlyphButton && widget.tooltip == tooltip,
    );

    testWidgets('a removed rule comes back when the removal is undone', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);
      await addRule(tester, '51413');

      await tester.tap(find.byTooltip(l10n.portForwardingRemove));
      await settle(tester);

      expect(find.text(l10n.portForwardingEmpty), findsOneWidget);
      expect(find.text(l10n.portForwardingRemoved), findsOneWidget);

      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await settle(tester);

      expect(find.text(l10n.portForwardingEmpty), findsNothing);
      expect(find.text('51413'), findsOneWidget);
      expect(
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.portForwarding,
        )],
        contains(PortForwardingPatch.tag),
      );
    });

    testWidgets('the undo writes with the screen gone, and says why it could '
        'not', (tester) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);
      await addRule(tester, '51413');
      String hook() =>
          session.containerFiles[PatchEntrypoint.hookPath(
            ServerPatchId.portForwarding,
          )] ??
          '';
      Iterable<String> busy(ToastQueueState toasts) => [
        for (final toast in [...toasts.visible, ...toasts.pending])
          if (toast.busy) toast.title,
      ];
      final said = <String>[];
      container.listen(
        toastQueueProvider,
        (_, toasts) => said.addAll(busy(toasts)),
      );

      Future<void> removeAndLeave() async {
        await tester.tap(find.byTooltip(l10n.portForwardingRemove));
        await settle(tester);
        expect(hook(), isNot(contains(PortForwardingPatch.tag)));
        container.read(routerProvider).go(AppRoutes.servers);
        await settle(tester);
        expect(find.byType(PortForwardingScreen), findsNothing);
      }

      await removeAndLeave();
      said.clear();
      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await settle(tester);
      expect(said, contains(l10n.portForwardingWriting));
      expect(hook(), contains(PortForwardingPatch.tag));
      expect(busy(container.read(toastQueueProvider)), isEmpty);

      await openForwarding(tester);
      await removeAndLeave();
      const refusal = SshFailure(SshFailureReason.unreachable);
      connectFailure = refusal;
      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await settle(tester);
      expect(hook(), isNot(contains(PortForwardingPatch.tag)));
      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        contains(refusal.localized(l10n)),
      );
      expect(busy(container.read(toastQueueProvider)), isEmpty);
      await tester.pumpAndSettle();
    });

    testWidgets('the port is knocked on from this device, not the server', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);
      await addRule(tester, '51413');

      await tester.tap(checkButton(l10n.portForwardingCheck));
      await settle(tester);

      // The public address: a server asking itself answers about no real path.
      expect(knocks, [('203.0.113.10', 51413)]);
      expect(find.text(l10n.portForwardingCheckOpen(51413)), findsOneWidget);
    });

    testWidgets('a refusal is told apart from silence', (tester) async {
      reachability = PortReachability.refused;
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);
      await addRule(tester, '51413');

      await tester.tap(checkButton(l10n.portForwardingCheck));
      await settle(tester);

      expect(find.text(l10n.portForwardingCheckRefused(51413)), findsOneWidget);
    });

    testWidgets('a network that answers for everything is not called open', (
      tester,
    ) async {
      reachability = PortReachability.answeredByNetwork;
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);
      await addRule(tester, '51413');

      await tester.tap(checkButton(l10n.portForwardingCheck));
      await settle(tester);

      expect(
        find.text(l10n.portForwardingCheckAnsweredByNetwork),
        findsOneWidget,
      );
    });

    testWidgets('a rule pointing here says the check is not worth much', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);

      expect(find.text(l10n.portForwardingCheckHereHint), findsNothing);

      await addRule(tester, '51413');

      expect(find.text(l10n.portForwardingCheckHereHint), findsNothing);

      channel.emitStatus(ConnectionStatus.connected);
      await settle(tester);

      expect(find.text(l10n.portForwardingCheckHereHint), findsOneWidget);

      // A tunnel left up keeps the session clock ticking past the test.
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle(tester);
    });

    testWidgets('a rule for UDP alone offers no knock, and says why', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);
      await addRule(tester, '51413', protocol: l10n.portForwardingProtocolUdp);

      expect(checkButton(l10n.portForwardingCheck), findsNothing);
      expect(find.text(l10n.portForwardingCheckUdpOnly), findsOneWidget);
    });

    testWidgets('a forwarding somebody else made is shown and left alone', (
      tester,
    ) async {
      session.answer(
        'iptables -t nat -S PREROUTING',
        stdout:
            '-A PREROUTING -i eth0 -p tcp -m tcp --dport 8080 '
            '-j DNAT --to-destination 172.17.0.9:8080\n',
      );
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);

      expect(find.text(l10n.portForwardingForeign), findsOneWidget);
      expect(find.textContaining('172.17.0.9:8080'), findsOneWidget);
      expect(
        session.commands.every((command) => !command.contains('drop_tagged')),
        isTrue,
      );
    });

    testWidgets('a port that is taken is refused by name', (tester) async {
      session.answer(
        'lsof -i -P -n',
        stdout: 'sshd 701 root 3u IPv4 1 0t0 TCP *:51413 (LISTEN)\n',
      );
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);

      await addRule(tester, '51413');

      expect(find.textContaining('51413'), findsAtLeastNWidgets(1));
      expect(find.text(l10n.portForwardingSaved), findsNothing);
    });

    testWidgets('a pool is set from its card, and the devices are told who '
        'may take from it', (tester) async {
      session.answer('go build', stdout: 'portmap-built');
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);

      await tester.tap(find.text(l10n.portForwardingPool));
      await settle(tester);
      await tester.enterText(
        find.descendant(
          of: find.byType(AppChipField),
          matching: find.byType(EditableText),
        ),
        '20000-20010',
      );
      await tester.tap(find.widgetWithText(AppButton, l10n.commonSave));
      await settle(tester);

      expect(find.text(l10n.portForwardingSaved), findsOneWidget);
      expect(
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.portForwarding,
        )],
        contains(PortForwardingPatch.policyPath),
      );
    });

    testWidgets('the SSH port of the server never goes into the pool', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);

      await tester.tap(find.text(l10n.portForwardingPool));
      await settle(tester);
      await tester.enterText(
        find.descendant(
          of: find.byType(AppChipField),
          matching: find.byType(EditableText),
        ),
        '20-30',
      );
      await tester.tap(find.widgetWithText(AppButton, l10n.commonSave));
      await settle(tester);

      expect(find.text(l10n.portForwardingSshPort(22)), findsOneWidget);
      expect(find.text(l10n.portForwardingSaved), findsNothing);
    });

    testWidgets('a badly typed port list is refused before anything is sent', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openForwarding(tester);

      await tester.tap(find.byTooltip(l10n.portForwardingAdd));
      await settle(tester);
      await tester.tap(find.widgetWithText(AppButton, l10n.commonAdd));
      await settle(tester);

      expect(find.text(l10n.portListErrorEmpty), findsOneWidget);
      expect(
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.portForwarding,
        )],
        isNull,
      );
    });
  });

  group('the rule set for devices', () {
    Future<void> openRules(WidgetTester tester) async {
      container
          .read(routerProvider)
          .go('${AppRoutes.managedRules}?id=server-1&container=$_container');
      await settle(tester);
    }

    Map<ServerPatchId, Map<String, Object?>> published(
      List<TrafficRule> rules,
    ) => {
      ServerPatchId.managedRules: encodeManagedRulesSettings(
        const ManagedRulesSource(address: '10.8.1.0', port: 8453),
        rules,
      ),
    };

    const rule = TrafficRule(
      kind: RuleKind.zone,
      value: 'example.ru',
      direction: RuleDirection.bypass,
    );

    testWidgets('a set already out is listed and asks nothing to publish', (
      tester,
    ) async {
      await addServer(patches: published(const [rule]));
      await pumpApp(tester);
      await openRules(tester);

      expect(find.text('example.ru'), findsOneWidget);
      final publish = tester.widget<AppButton>(
        find.widgetWithText(AppButton, l10n.managedRulesPublish),
      );
      expect(publish.onPressed, isNull);
    });

    testWidgets('an emptied set is published, so the devices learn of it', (
      tester,
    ) async {
      session.containerFiles[containerPathsOf(DockerContainer.awg).config] =
          '[Interface]\nAddress = 10.8.1.0/24\n';
      await addServer(patches: published(const [rule]));
      await pumpApp(tester);
      await openRules(tester);

      await tester.tap(find.byTooltip(l10n.commonDelete));
      await settle(tester);
      await tester.tap(
        find.widgetWithText(AppButton, l10n.managedRulesPublish),
      );
      await settle(tester);

      expect(find.text(l10n.managedRulesPublished), findsOneWidget);
      final stored = container
          .read(serversControllerProvider)
          .value
          ?.servers
          .single
          .containers
          .single
          .settingsOfPatch(ServerPatchId.managedRules);
      expect(stored, isNotEmpty);
      expect(decodeManagedRules(stored ?? const {}), isEmpty);
      expect(
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.tunnelResponder,
        )],
        contains('nc -lk -s 10.8.1.0'),
        reason: 'a container installed before its responder gets one',
      );
    });

    testWidgets('with AmneziaDNS the set is the whole server\'s, and the '
        'entrance answering its own takes it too', (tester) async {
      session
        ..containerFiles[containerPathsOf(DockerContainer.awg).config] =
            '[Interface]\nAddress = 10.8.1.0/24\n'
        ..answer(
          PatchHostHooks.agentStateCommand,
          stdout: 'true ${PatchHostHooks.agentRevision}\n',
        );
      final installed = withAmneziaDnsService(
        await addServer(patches: published(const [rule])),
      );
      final record = amneziaDnsRecordOf(installed);
      if (record == null) fail('AmneziaDNS has no record');
      await container
          .read(serversControllerProvider.notifier)
          .replace(
            installed.withContainer(
              record.withPatch(
                ServerPatchId.managedRules,
                encodeManagedRulesSettings(amneziaDnsRulesSource, const [rule]),
              ),
            ),
          );
      await pumpApp(tester);
      container
          .read(routerProvider)
          .go('${AppRoutes.managedRules}?id=server-1&container=');
      await settle(tester);

      await tester.tap(find.text(l10n.managedRulesHint));
      await settle(tester);
      expect(find.text(l10n.managedRulesIntroServer), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.commonDelete));
      await settle(tester);
      await tester.tap(
        find.widgetWithText(AppButton, l10n.managedRulesPublish),
      );
      await settle(tester);

      expect(find.text(l10n.managedRulesPublished), findsOneWidget);
      final stored = container
          .read(serversControllerProvider)
          .value
          ?.servers
          .single;
      Map<String, Object?> setOf(ContainerConfig? record) =>
          record?.settingsOfPatch(ServerPatchId.managedRules) ?? const {};
      expect(
        setOf(stored == null ? null : amneziaDnsRecordOf(stored)),
        encodeManagedRulesSettings(amneziaDnsRulesSource, const []),
      );
      final entrance = stored?.tunnelContainers.single;
      expect(entrance?.hasPatch(ServerPatchId.managedRules), isTrue);
      expect(decodeManagedRules(setOf(entrance)), isEmpty);
      expect(
        session.containerFiles['${AmneziaDns.dataDirectory}/'
            'managed-rules/rules.json'],
        isNot(contains('example.ru')),
      );
    });
  });

  group('the range of entrance ports', () {
    Future<void> openRange(WidgetTester tester) async {
      container
          .read(routerProvider)
          .go('${AppRoutes.portRange}?id=server-1&container=$_container');
      await settle(tester);
    }

    /// Every host hook is staged in `/tmp` before `sudo install` moves it.
    String hostHooks() =>
        [for (final bytes in session.uploadedFiles.values) utf8.decode(bytes)]
            .join('\n');

    Finder hoppingSwitch() =>
        find.widgetWithText(AppSwitchTile, l10n.portRangeHopping);

    ServerPortRange? storedBand() => decodePortRange(
      container
              .read(serversControllerProvider)
              .value
              ?.servers
              .first
              .tunnelContainerNamed(_container)
              ?.settingsOfPatch(ServerPatchId.portRange) ??
          const {},
    );

    /// The band's field stands first, in one row with the button.
    Finder bandField() => find.byType(AppTextField).first;

    Future<void> setBand(WidgetTester tester, String band) async {
      await tester.enterText(bandField(), band);
      await settle(tester);
      await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
      await settle(tester);
    }

    testWidgets('a server with no band says so, and warns about the firewall', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openRange(tester);

      expect(find.text(l10n.portRangeEmpty), findsOneWidget);
      await tester.tap(find.text(l10n.patchPortRangeWarning));
      await settle(tester);
      expect(find.text(l10n.serverFirewallNotice), findsOneWidget);
    });

    testWidgets('a band is applied as one rule on the machine', (tester) async {
      await addServer();
      await pumpApp(tester);
      await openRange(tester);

      await setBand(tester, '20000-20100');

      expect(find.text(l10n.portRangeSaved), findsOneWidget);
      expect(hostHooks(), contains(PortRangePatch.tag));
      expect(hostHooks(), contains('--dport 20000:20100'));
    });

    testWidgets('what a band costs is said before it is open', (tester) async {
      await addServer();
      await pumpApp(tester);
      await openRange(tester);

      expect(find.text(l10n.patchPortRangeWarning), findsOneWidget);
      expect(hostHooks(), isNot(contains(PortRangePatch.tag)));
    });

    testWidgets('a band holding a port that is taken is refused by name', (
      tester,
    ) async {
      session.answer(
        'lsof -i -P -n',
        stdout: 'sshd 701 root 3u IPv4 1 0t0 TCP *:20022 (LISTEN)\n',
      );
      await addServer();
      await pumpApp(tester);
      await openRange(tester);

      await setBand(tester, '20000-20100');

      expect(find.textContaining('20022'), findsAtLeastNWidgets(1));
      expect(find.textContaining('sshd'), findsAtLeastNWidgets(1));
      expect(hostHooks(), isNot(contains(PortRangePatch.tag)));
    });

    testWidgets('more than one band is refused before anything is sent', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openRange(tester);

      await setBand(tester, '20000-20100, 30000-30100');

      expect(find.text(l10n.portRangeErrorSingle), findsOneWidget);
      expect(hostHooks(), isNot(contains(PortRangePatch.tag)));
    });

    testWidgets('the band is taken away, and the stock port is not', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openRange(tester);
      await setBand(tester, '20000-20100');

      await tester.tap(find.widgetWithText(AppButton, l10n.portRangeRemove));
      await settle(tester);

      expect(find.text(l10n.portRangeEmpty), findsOneWidget);
      expect(
        session.commands.any(
          (command) =>
              command.contains('drop_tagged') &&
              command.contains(PortRangePatch.tag),
        ),
        isTrue,
      );

      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await settle(tester);

      expect(find.text(l10n.portRangeEmpty), findsNothing);
      expect(storedBand()?.ports, const PortRange(20000, 20100));
    });

    testWidgets('a band is applied without hopping until it is asked for', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openRange(tester);

      await setBand(tester, '20000-20100');

      expect(storedBand()?.hopping.enabled, isFalse);
      expect(storedBand()?.hopPlan, isNull);
    });

    testWidgets('the cadence is stored beside the band it moves inside', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openRange(tester);

      await tester.tap(hoppingSwitch());
      await settle(tester);
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.portRangeHoppingPeriod),
        '30-90',
      );
      await settle(tester);
      await setBand(tester, '20000-20100');

      final plan = storedBand()?.hopPlan;
      expect(plan?.ports, const PortRange(20000, 20100));
      expect(plan?.minPeriod, const Duration(seconds: 30));
      expect(plan?.maxPeriod, const Duration(seconds: 90));
    });

    testWidgets(
      'a cadence that is not one is refused before anything is sent',
      (tester) async {
        await addServer();
        await pumpApp(tester);
        await openRange(tester);

        await tester.tap(hoppingSwitch());
        await settle(tester);
        await tester.enterText(
          find.widgetWithText(AppTextField, l10n.portRangeHoppingPeriod),
          '90-30',
        );
        await settle(tester);
        await setBand(tester, '20000-20100');

        expect(
          find.text(
            l10n.portRangeHoppingErrorPeriod(
              minimumHopPeriod.inSeconds,
              maximumHopPeriod.inSeconds,
            ),
          ),
          findsOneWidget,
        );
        expect(hostHooks(), isNot(contains(PortRangePatch.tag)));
      },
    );

    testWidgets('a fixed entrance offers no cadence, and says why', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openRange(tester);

      await tester.tap(find.text(l10n.portRangeSelectionFixed));
      await settle(tester);

      expect(find.text(l10n.portRangeHoppingFixed), findsOneWidget);
      expect(tester.widget<AppSwitchTile>(hoppingSwitch()).onChanged, isNull);
      expect(
        find.widgetWithText(AppTextField, l10n.portRangeHoppingPeriod),
        findsNothing,
      );
    });

    testWidgets('a band with a fixed entrance is stored without hopping', (
      tester,
    ) async {
      await addServer();
      await pumpApp(tester);
      await openRange(tester);

      await tester.tap(hoppingSwitch());
      await settle(tester);
      await tester.tap(find.text(l10n.portRangeSelectionFixed));
      await settle(tester);
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.portRangeFixedPort),
        '20050',
      );
      await settle(tester);
      await setBand(tester, '20000-20100');

      expect(storedBand()?.selection, PortSelection.fixed);
      expect(storedBand()?.hopping.enabled, isFalse);
    });
  });

  group('a write the screen is left during', () {
    ContainerConfig? record() => container
        .read(serversControllerProvider)
        .value
        ?.servers
        .single
        .tunnelContainerNamed(_container);

    /// Leaves with the server busy on what [press] asked, then lets it answer.
    Future<void> leaveDuring(
      WidgetTester tester,
      Future<void> Function() press,
    ) async {
      final answered = Completer<void>();
      session.hold(RegExp('.'), answered.future);
      connectHeld = answered.future;
      await press();
      await settle(tester);
      container.read(routerProvider).go(AppRoutes.servers);
      await settle(tester);
      answered.complete();
      await settle(tester);
      await settle(tester);
    }

    Future<void> openOf(WidgetTester tester, String route) async {
      await pumpApp(tester);
      container
          .read(routerProvider)
          .go('$route?id=server-1&container=$_container');
      await settle(tester);
    }

    testWidgets('a published set is recorded', (tester) async {
      session.containerFiles[containerPathsOf(DockerContainer.awg).config] =
          '[Interface]\nAddress = 10.8.1.0/24\n';
      await addServer(
        patches: {
          ServerPatchId.managedRules: encodeManagedRulesSettings(
            const ManagedRulesSource(address: '10.8.1.0', port: 8453),
            const [
              TrafficRule(
                kind: RuleKind.zone,
                value: 'example.ru',
                direction: RuleDirection.bypass,
              ),
            ],
          ),
        },
      );
      await openOf(tester, AppRoutes.managedRules);
      await tester.tap(find.byTooltip(l10n.commonDelete));
      await settle(tester);

      await leaveDuring(
        tester,
        () => tester.tap(
          find.widgetWithText(AppButton, l10n.managedRulesPublish),
        ),
      );

      expect(
        decodeManagedRules(
          record()?.settingsOfPatch(ServerPatchId.managedRules) ?? const {},
        ),
        isEmpty,
      );
      expect(find.text(l10n.managedRulesPublished), findsOneWidget);
      await tester.pumpAndSettle();
    });

    for (final (blocks, outcome) in [
      (false, 'goes on past the check of XRay'),
      (true, 'stops where XRay would be asked about'),
    ]) {
      testWidgets('a set of the whole server $outcome', (tester) async {
        session
          ..containerFiles[xrayContainerPaths.config] = jsonEncode({
            'outbounds': [
              if (blocks) {'protocol': 'freedom'},
            ],
          })
          ..answer(
            PatchHostHooks.agentStateCommand,
            stdout: 'true ${PatchHostHooks.agentRevision}\n',
          );
        const rule = TrafficRule(
          kind: RuleKind.zone,
          value: 'example.ru',
          direction: RuleDirection.bypass,
        );
        final added = await addServer();
        final xray = decodeServer(
          id: 'xray',
          json: xrayIssuedServerJson(),
        ).tunnelContainers.single;
        final installed = withAmneziaDnsService(
          added.copyWith(containers: [...added.containers, xray]),
        );
        final record = amneziaDnsRecordOf(installed);
        if (record == null) fail('AmneziaDNS has no record');
        final servers = container.read(serversControllerProvider.notifier);
        await servers.replace(
          installed.withContainer(
            record.withPatch(
              ServerPatchId.managedRules,
              encodeManagedRulesSettings(amneziaDnsRulesSource, const [rule]),
            ),
          ),
        );
        await pumpApp(tester);
        container
            .read(routerProvider)
            .go('${AppRoutes.managedRules}?id=server-1&container=');
        await settle(tester);
        await tester.tap(find.byTooltip(l10n.commonDelete));
        await settle(tester);

        await leaveDuring(
          tester,
          () => tester.tap(
            find.widgetWithText(AppButton, l10n.managedRulesPublish),
          ),
        );

        final stored = container
            .read(serversControllerProvider)
            .value
            ?.servers
            .single;
        final published = decodeManagedRules(
          (stored == null ? null : amneziaDnsRecordOf(stored))?.settingsOfPatch(
                ServerPatchId.managedRules,
              ) ??
              const {},
        );
        expect(published, blocks ? [rule] : isEmpty);
        expect(find.byType(AppDialog), findsNothing);
        await tester.pumpAndSettle();
      });
    }

    testWidgets('a patch switched on is recorded', (tester) async {
      await addServer();
      await pumpApp(tester);
      await openPatches(tester);
      await tester.tap(find.byType(AppSwitch).first);
      await settle(tester);

      await leaveDuring(
        tester,
        () => tester.tap(find.widgetWithText(AppButton, l10n.serverPatchApply)),
      );

      expect(record()?.patches.keys, hasLength(1));
      expect(find.text(l10n.serverPatchApplied), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('an address the server goes out by is recorded', (
      tester,
    ) async {
      session.answer('ip -4', stdout: 'inet 203.0.113.11/24 scope global\n');
      await addServer(
        patches: {
          ServerPatchId.outboundAddress: {
            OutboundAddressPatch.addressKey: '203.0.113.11',
          },
        },
      );
      await openOf(tester, AppRoutes.outboundAddress);
      await tester.tap(find.byType(AppSwitch));
      await settle(tester);

      await leaveDuring(
        tester,
        () => tester.tap(find.widgetWithText(AppButton, l10n.commonSave)),
      );

      expect(
        OutboundAddressPatch.separatesEgress(
          record()?.settingsOfPatch(ServerPatchId.outboundAddress) ?? const {},
        ),
        isTrue,
      );
      expect(find.text(l10n.outboundAddressSaved), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('chosen bans are recorded', (tester) async {
      session.answer('ban_tools=', stdout: 'ban_tools=1\n');
      await addServer();
      await openOf(tester, AppRoutes.exitBan);
      await tester.tap(find.text(l10n.exitBanMail));
      await tester.tap(find.text(l10n.exitBanRussia));
      await settle(tester);

      await leaveDuring(
        tester,
        () => tester.tap(find.widgetWithText(AppButton, l10n.commonApply)),
      );

      expect(
        decodeExitBans(
          record()?.settingsOfPatch(ServerPatchId.exitBan) ?? const {},
        ),
        {ExitBan.mail, ExitBan.russia},
      );
      expect(find.text(l10n.serverPatchApplied), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('lifted bans are recorded', (tester) async {
      await addServer(
        patches: {
          ServerPatchId.exitBan: encodeExitBans(const {ExitBan.vk}),
        },
      );
      await openOf(tester, AppRoutes.exitBan);
      expect(record()?.hasPatch(ServerPatchId.exitBan), isTrue);

      await leaveDuring(
        tester,
        () => tester.holdToConfirm(
          find.widgetWithText(AppHoldButton, l10n.exitBanRemove),
        ),
      );

      expect(record()?.hasPatch(ServerPatchId.exitBan), isFalse);
      expect(find.text(l10n.serverPatchRemoved), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a WARP exit taken off is recorded', (tester) async {
      await addServer(
        patches: {
          ServerPatchId.warpExit: WarpExitPatch.encodeServices({
            CheckedService.chatGpt,
          }),
        },
      );
      await openOf(tester, AppRoutes.warpExit);
      expect(record()?.hasPatch(ServerPatchId.warpExit), isTrue);

      await leaveDuring(
        tester,
        () => tester.holdToConfirm(
          find.widgetWithText(AppHoldButton, l10n.warpExitRemove),
        ),
      );

      expect(record()?.hasPatch(ServerPatchId.warpExit), isFalse);
      expect(find.text(l10n.serverPatchRemoved), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('a running Tor says how far it got into its network', (
    tester,
  ) async {
    session
      ..answer(
        'iptables -t nat -S PREROUTING',
        stdout:
            '-A PREROUTING -m comment --comment "verqis-tor:amnezia-awg:"\n'
            'tor=running\n',
      )
      ..answer(
        TorOnionPatch.logPath,
        stdout:
            '[warn] Problem bootstrapping. Stuck at 5% (conn): '
            'Connecting to a relay\ntor_log=read\n',
      );
    await addServer(patches: {ServerPatchId.torOnion: const {}});
    await pumpApp(tester);
    await openPatches(tester);
    // The stage shows what the probe read before the row it comes from.
    expect(find.text(l10n.patchTorOnionTitle), findsNWidgets(2));
    await tester.scrollUntilVisible(
      find.text(l10n.patchTorOnionTitle).last,
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.textContaining(l10n.patchTorStuck(5)), findsWidgets);
  });

  testWidgets('a patch turned on elsewhere offers no switch of its own', (
    tester,
  ) async {
    await addServer();
    await pumpApp(tester);
    await openPatches(tester);

    expect(find.text(l10n.patchIsolationTitle), findsOneWidget);
    expect(find.text(l10n.patchKeyExpiryTitle), findsOneWidget);
    expect(find.text(l10n.patchAccessLimitsTitle), findsOneWidget);
    expect(find.textContaining(l10n.serverPatchElsewhere), findsNothing);
    expect(find.byType(AppSwitchTile), findsWidgets);

    await tester.tap(find.text(l10n.patchKeyExpiryTitle));
    await settle(tester);

    expect(find.text(l10n.serverPatchElsewhere), findsOneWidget);
  });
}
