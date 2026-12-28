import 'dart:convert';

import 'package:verqis_client/data/install/chain_stay.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/rebuild_guard.dart';
import 'package:verqis_client/data/install/server_mover.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/features/protocols/xray_settings_screen.dart';
import 'package:verqis_client/features/servers/migrate_providers.dart';

import '../../data/install/recording_install_foreground.dart';

import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/managed_rules_codec.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/managed_rules_dns.dart';
import 'package:verqis_client/data/subscription/provider_rules_codec.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/features/servers/provider_rules_providers.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/host_checks.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/fallback_scope.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/data/share/issued_configs.dart';
import 'package:verqis_client/features/share/share_providers.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/data/install/patches/outbound_address_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';
import 'machine_container.dart';

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late FakeSshSession session;
  late ProviderContainer container;
  late List<ProbeTarget> asked;
  late ProbeResult answer;

  setUp(() async {
    asked = <ProbeTarget>[];
    answer = const ProbeSilence();
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    channel = FakeTunnelChannel();
    session = FakeSshSession();
    container = await machineContainer(
      session,
      channel: channel,
      overrides: [
        installForegroundProvider.overrideWithValue(
          RecordingInstallForeground(),
        ),
        serverMoverProvider.overrideWithValue(
          ({required openSource, required openTarget}) => ServerMover(
            openSource: openSource,
            openTarget: openTarget,
            guard: _ReadyGuard(),
            clearContainer: (session, container, {required hostName}) async {},
            installContainer: (
              session,
              container,
              config, {
              required hostName,
              required credentials,
              required inPlace,
            }) => const Stream<InstallProgress>.empty(),
          ),
        ),
        probeRunnerProvider.overrideWithValue((target, {until}) async {
          asked.add(target);
          return answer;
        }),
      ],
    );
  });

  Future<void> openCard(WidgetTester tester, Map<String, Object?> json) async {
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(decodeServer(id: 'server-1', json: json));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go('${AppRoutes.serverDetails}?id=server-1');
    await tester.pumpAndSettle();
  }

  Future<void> openMachine(
    WidgetTester tester,
    Map<String, Object?> json,
  ) async {
    await openCard(tester, json);
    container.read(routerProvider).go('${AppRoutes.hostStatus}?id=server-1');
    await tester.pumpAndSettle();
  }

  Future<void> unfoldKeys(WidgetTester tester) async {
    final row = find.text(l10n.serverDetailsKeys);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  Future<void> holdAction(
    WidgetTester tester,
    String label, {
    Duration duration = AppHoldButton.holdDuration,
  }) async {
    final button = find.widgetWithText(AppHoldButton, label);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.holdToConfirm(button, duration: duration);
  }

  Future<void> tapProtocol(WidgetTester tester) async {
    await tester.tap(find.text(l10n.serverDetailsProtocol));
    await tester.pumpAndSettle();
  }

  String? storedDefault() => container
      .read(serversControllerProvider)
      .value!
      .servers
      .single
      .defaultContainerName;

  testWidgets('the relay of a cascade is named as the address of issued keys', (
    tester,
  ) async {
    final json = amneziaAdminServerJson();
    final entry = (json['containers']! as List).first as Map<String, Object?>;
    (entry['awg']! as Map<String, Object?>)[ConfigKeys.cascadeEndpoint] =
        '198.51.100.7';

    await openCard(tester, json);

    expect(find.text('198.51.100.7'), findsOneWidget);
    expect(find.text(l10n.serverPublicHostNone), findsNothing);
  });

  group('how far a walk goes from the server', () {
    testWidgets('is not offered while the walk is off', (tester) async {
      await openCard(tester, amneziaServerJson());

      expect(find.text(l10n.fallbackScopeTitle), findsNothing);
    });

    testWidgets('says what each choice reaches and stores the one taken', (
      tester,
    ) async {
      await container
          .read(connectionFallbackEnabledControllerProvider.notifier)
          .set(enabled: true);
      await openCard(tester, twoContainerServerJson());

      expect(find.text(l10n.fallbackScopeNoGroup), findsOneWidget);
      expect(find.text(l10n.fallbackScopeReach(3, 1)), findsNWidgets(2));

      await tester.ensureVisible(find.text(l10n.fallbackScopeServer));
      await tester.tap(find.text(l10n.fallbackScopeServer));
      await tester.pumpAndSettle();

      expect(
        container
            .read(serversControllerProvider)
            .value!
            .servers
            .single
            .fallbackScope,
        FallbackScope.server,
      );
    });
  });

  group('the server a session goes through first', () {
    testWidgets('is chosen as direct until one is set', (tester) async {
      await openCard(tester, amneziaServerJson());

      expect(find.text(l10n.clientEntryTitle), findsOneWidget);
      expect(find.text(l10n.clientEntryDirect), findsOneWidget);
    });

    testWidgets('of several entrances folds under one row that sums them', (
      tester,
    ) async {
      await openCard(tester, twoContainerServerJson());

      expect(find.text(l10n.clientEntryTitle), findsOneWidget);
      expect(find.text(l10n.clientEntryDirect), findsOneWidget);

      await tester.ensureVisible(find.text(l10n.clientEntryTitle));
      await tester.tap(find.text(l10n.clientEntryTitle));
      await tester.pumpAndSettle();

      expect(find.text(l10n.clientEntryTitle), findsOneWidget);
      expect(find.text(l10n.clientEntryDirect), findsNWidgets(3));
    });

    testWidgets('a set one is named and can be dropped', (tester) async {
      await container.read(serversControllerProvider.future);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'entry',
              json: amneziaServerJson(name: 'Tallinn'),
            ),
          );
      final json = amneziaServerJson();
      final server = decodeServer(id: 'server-1', json: json);
      final chained = server.withContainer(
        server.containers.single.copyWith(
          clientEntry: const ClientEntry(
            serverId: 'entry',
            container: 'amnezia-awg',
          ),
        ),
      );
      await container.read(serversControllerProvider.notifier).add(chained);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await tester.pumpAndSettle();
      container
          .read(routerProvider)
          .go('${AppRoutes.serverDetails}?id=server-1');
      await tester.pumpAndSettle();

      expect(find.text(l10n.clientEntryThrough('Tallinn')), findsOneWidget);

      await tester.tap(find.byTooltip(l10n.clientEntryDirect));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      ClientEntry? entry() => container
          .read(serversControllerProvider)
          .value!
          .servers
          .withId('server-1')!
          .containers
          .single
          .clientEntry;
      expect(entry(), isNull);

      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        entry(),
        const ClientEntry(serverId: 'entry', container: 'amnezia-awg'),
      );
    });

    testWidgets('a second one is chosen under it and goes with it', (
      tester,
    ) async {
      final servers = container.read(serversControllerProvider.notifier);
      await container.read(serversControllerProvider.future);
      for (final (id, name) in [('entry', 'Tallinn'), ('spare', 'Riga')]) {
        await servers.add(
          decodeServer(
            id: id,
            json: amneziaServerJson(name: name),
          ),
        );
      }
      await openCard(tester, amneziaServerJson());
      expect(find.text(l10n.clientEntrySpareTitle), findsNothing);

      Future<void> choose(String row, String name) async {
        await tester.tap(find.text(row));
        await tester.pumpAndSettle();
        await tester.tap(find.text(name).last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      ContainerConfig stored() => container
          .read(serversControllerProvider)
          .value!
          .servers
          .withId('server-1')!
          .containers
          .single;

      await choose(l10n.clientEntryTitle, 'Tallinn');
      await choose(l10n.clientEntrySpareTitle, 'Tallinn');
      expect(stored().spareEntry, isNull);
      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        [l10n.clientEntrySpareSame],
      );
      await tester.pumpAndSettle();

      await choose(l10n.clientEntrySpareTitle, 'Riga');
      expect(
        stored().spareEntry,
        const ClientEntry(serverId: 'spare', container: 'amnezia-awg'),
      );
      expect(find.text(l10n.clientEntryThrough('Riga')), findsOneWidget);

      await tester.tap(find.byTooltip(l10n.clientEntryDirect));
      await tester.pumpAndSettle();
      expect(stored().clientEntry, isNull);
      expect(stored().spareEntry, isNull);
      expect(find.text(l10n.clientEntrySpareTitle), findsNothing);
    });

    testWidgets('more are added up to four servers, each in its place', (
      tester,
    ) async {
      final servers = container.read(serversControllerProvider.notifier);
      await container.read(serversControllerProvider.future);
      for (final (id, name) in [
        ('a', 'Tallinn'),
        ('b', 'Riga'),
        ('c', 'Vilnius'),
      ]) {
        await servers.add(
          decodeServer(
            id: id,
            json: amneziaServerJson(name: name),
          ),
        );
      }
      await openCard(tester, amneziaServerJson());

      Future<void> choose(Finder row, String name) async {
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
      }

      List<String> chain() => [
        for (final hop
            in container
                .read(serversControllerProvider)
                .value!
                .servers
                .withId('server-1')!
                .containers
                .single
                .hopsBefore)
          hop.serverId,
      ];

      expect(find.text(l10n.clientHopTitle), findsNothing);
      await choose(find.text(l10n.clientEntryTitle), 'Tallinn');
      await choose(find.text(l10n.clientHopTitle), 'Riga');
      await choose(find.text(l10n.clientHopTitle).last, 'Tallinn');
      expect(chain(), ['a', 'b']);

      await choose(find.text(l10n.clientHopTitle).last, 'Vilnius');
      expect(chain(), ['a', 'b', 'c']);
      expect(find.text(l10n.clientHopNone), findsNothing);

      await tester.tap(find.byTooltip(l10n.clientHopDrop).first);
      await tester.pumpAndSettle();
      expect(chain(), ['b', 'c']);
    });

    testWidgets('a subnet is kept on a server of the chain', (tester) async {
      final servers = container.read(serversControllerProvider.notifier);
      await container.read(serversControllerProvider.future);
      await servers.add(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'Tallinn'),
        ),
      );
      await openCard(tester, amneziaServerJson());
      await tester.tap(find.text(l10n.clientEntryTitle));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tallinn').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text(l10n.clientStayTitle('Tallinn')));
      await tester.tap(find.text(l10n.clientStayTitle('Tallinn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.multihopStaySubnets));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '192.0.2.0/24');
      await tester.tap(find.text(l10n.commonApply).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.commonSave).last);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await tester.pumpAndSettle();

      final stay = container
          .read(serversControllerProvider)
          .value!
          .servers
          .withId('server-1')!
          .containers
          .single
          .clientEntry!
          .stay;
      expect(stay.subnets, ['192.0.2.0/24']);
      expect(unpackRanges(stay.packedRanges), ['192.0.2.0/24']);
      expect(find.text('192.0.2.0/24'), findsOneWidget);
    });

    testWidgets('XRay servers are not let apart', (tester) async {
      final servers = container.read(serversControllerProvider.notifier);
      await container.read(serversControllerProvider.future);
      await servers.add(
        decodeServer(
          id: 'a',
          json: xrayIssuedServerJson()..['description'] = 'Tallinn',
        ),
      );
      await servers.add(
        decodeServer(
          id: 'b',
          json: amneziaServerJson(name: 'Riga'),
        ),
      );
      await openCard(tester, xrayIssuedServerJson());

      for (final (row, name) in [
        (l10n.clientEntryTitle, 'Tallinn'),
        (l10n.clientHopTitle, 'Riga'),
      ]) {
        await tester.tap(find.text(row));
        await tester.pumpAndSettle();
        await tester.tap(find.text(name).last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        [l10n.failureConfigChainSplitsXray],
      );
      await tester.pumpAndSettle();
    });

    testWidgets('an XRay one is not put past the zones of an earlier one', (
      tester,
    ) async {
      final servers = container.read(serversControllerProvider.notifier);
      await container.read(serversControllerProvider.future);
      await servers.add(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'Tallinn'),
        ),
      );
      await servers.add(
        decodeServer(
          id: 'b',
          json: xrayIssuedServerJson()..['description'] = 'Riga',
        ),
      );
      await openCard(tester, amneziaServerJson());
      Server stored() => container
          .read(serversControllerProvider)
          .value!
          .servers
          .withId('server-1')!;
      final held = stored().containers.single.goingThrough(const [
        ClientEntry(
          serverId: 'a',
          container: 'amnezia-awg',
          stay: ChainStay(subnets: ['192.0.2.0/24'], packedRanges: 'AA'),
        ),
      ]);
      await servers.replace(stored().withContainer(held));
      await tester.pumpAndSettle();

      Future<void> addRiga() async {
        await tester.ensureVisible(find.text(l10n.clientHopTitle));
        await tester.tap(find.text(l10n.clientHopTitle));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Riga').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      await addRiga();

      final toast = container.read(toastQueueProvider).visible.single;
      expect(toast.title, l10n.failureConfigChainStay);
      expect(toast.description, 'Tallinn');
      expect(toast.descriptionPrivacy, PrivacyCategory.names);
      expect(stored().containers.single.hopsBefore, held.hopsBefore);

      await servers.replace(
        stored().withContainer(
          held.goingThrough([held.hopsBefore.single.keeping(ChainStay.none)]),
        ),
      );
      await tester.pumpAndSettle();
      await addRiga();
      expect(stored().containers.single.hopsBefore, hasLength(2));
      await tester.pumpAndSettle();
    });

    testWidgets('may be of the other family', (tester) async {
      await container.read(serversControllerProvider.future);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'entry',
              json: xrayIssuedServerJson()..['description'] = 'Tallinn',
            ),
          );
      await openCard(tester, amneziaServerJson());

      await tester.tap(find.text(l10n.clientEntryTitle));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tallinn').last);
      await tester.pumpAndSettle();

      final stored = container
          .read(serversControllerProvider)
          .value!
          .servers
          .withId('server-1')!;
      expect(
        stored.containers.single.clientEntry,
        const ClientEntry(serverId: 'entry', container: 'amnezia-xray'),
      );
    });
  });

  group('the protocol on a server card', () {
    testWidgets('offers no choice with one way in', (tester) async {
      await openCard(tester, amneziaServerJson());

      await tapProtocol(tester);

      expect(find.byType(AppChoiceList<String>), findsNothing);
    });

    testWidgets('offers no choice when only one container can connect', (
      tester,
    ) async {
      final json = twoContainerServerJson();
      final awg = (json['containers']! as List).first as Map<String, Object?>;
      (awg['awg']! as Map<String, Object?>).remove('last_config');
      await openCard(tester, json);

      await tapProtocol(tester);

      expect(find.byType(AppChoiceList<String>), findsNothing);
    });

    testWidgets('a protocol picked among two becomes the default', (
      tester,
    ) async {
      await openCard(tester, twoContainerServerJson());

      await tapProtocol(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(AppChoiceList<String>),
          matching: find.text('VLESS · TCP · REALITY'),
        ),
      );
      await tester.pumpAndSettle();

      expect(storedDefault(), 'amnezia-xray');
      expect(find.text('VLESS · TCP · REALITY'), findsOneWidget);
    });

    testWidgets('a tunnel up on this server moves onto the one chosen', (
      tester,
    ) async {
      await openCard(tester, twoContainerServerJson());
      container.read(connectionStateControllerProvider);
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'server-1'),
      );
      await tester.pumpAndSettle();
      channel.reconfigureAnswer = true;

      await tapProtocol(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(AppChoiceList<String>),
          matching: find.text('VLESS · TCP · REALITY'),
        ),
      );
      await tester.pumpAndSettle();

      expect(storedDefault(), 'amnezia-xray');
      expect(
        channel.reconfiguredWith.last[ConfigKeys.sessionContainer],
        'amnezia-xray',
      );

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });
  });

  group('the subnet inside the tunnel', () {
    Map<String, Object?> imported() => switch (importConfigFromText(awgConf)) {
      Success(:final value) => encodeServer(value.server),
      Failure(:final failure) => fail('expected a server, got $failure'),
    };

    List<String> declared() => container
        .read(serversControllerProvider)
        .value!
        .servers
        .single
        .containers
        .single
        .tunnelSubnets;

    Future<void> declare(WidgetTester tester, String text) async {
      await tester.tap(find.text(l10n.protocolTunnelSubnet));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.byType(TextField),
        ),
        text,
      );
      await tester.tap(find.text(l10n.commonApply));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('says the subnet of an imported file is a guess', (
      tester,
    ) async {
      await openCard(tester, imported());

      expect(
        find.text(l10n.protocolTunnelSubnetGuessed('10.8.1.0/24')),
        findsOneWidget,
      );
    });

    testWidgets('a subnet typed in is kept', (tester) async {
      await openCard(tester, imported());

      await declare(tester, '10.8.7.9/16');

      expect(declared(), ['10.8.0.0/16']);
      expect(find.text('10.8.0.0/16'), findsOneWidget);
    });

    testWidgets('a subnet without the tunnel address is not saved', (
      tester,
    ) async {
      await openCard(tester, imported());

      await declare(tester, '192.168.5.0/24');

      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        [l10n.protocolTunnelSubnetMissesAddress('10.8.1.3')],
      );
      expect(declared(), isEmpty);
    });
  });

  group('the address and ports this device dials', () {
    Server stored() =>
        container.read(serversControllerProvider).value!.servers.single;

    Future<void> move(
      WidgetTester tester,
      String host,
      String port, {
      bool keepMachine = false,
    }) async {
      await tester.tap(find.text(l10n.serverEndpointTitle));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(AppDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), host);
      await tester.enterText(fields.at(1), port);
      if (keepMachine) {
        await tester.tap(find.text(l10n.serverEndpointMachineMoved));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(l10n.commonApply));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Iterable<(String, int)> askedAt(String host) => asked
        .whereType<HandshakeTarget>()
        .where((target) => target.host == host)
        .map((target) => (target.host, target.port));

    Iterable<String> toasts() =>
        container.read(toastQueueProvider).visible.map((toast) => toast.title);

    testWidgets('a key without SSH dials the new address, asked first', (
      tester,
    ) async {
      answer = const ProbeAnswered(Duration(milliseconds: 40));
      await openCard(tester, amneziaServerJson());

      await move(tester, '198.51.100.8', '2000');

      expect(askedAt('198.51.100.8'), [('198.51.100.8', 2000)]);
      expect(stored().hostName, '198.51.100.8');
      expect(toasts(), contains(l10n.serverEndpointAnswered));
    });

    testWidgets('a server that does not answer is kept all the same', (
      tester,
    ) async {
      await openCard(tester, amneziaServerJson());

      await move(tester, '198.51.100.8', '2000');

      expect(stored().hostName, '198.51.100.8');
      expect(toasts(), contains(l10n.serverEndpointSilent));
    });

    Map<String, Object?> withSsh() => amneziaServerJson(name: '203.0.113.10')
      ..['userName'] = 'root'
      ..['password'] = 'secret';

    String dialledHost() => switch (stored().defaultContainer?.protocolConfig) {
      AwgProtocolConfig(:final clientConfig?) => clientConfig.hostName,
      _ => fail('no AmneziaWG client'),
    };

    testWidgets('with SSH the machine moves along with the way in', (
      tester,
    ) async {
      answer = const ProbeAnswered(Duration(milliseconds: 40));
      await openCard(tester, withSsh());

      await move(tester, '198.51.100.8', '2000');

      expect(stored().hostName, '198.51.100.8');
      expect(stored().name, '198.51.100.8');
      expect(dialledHost(), '198.51.100.8');
      expect(toasts(), contains(l10n.serverEndpointAnswered));
    });

    testWidgets('with SSH the machine can stay where its session opens', (
      tester,
    ) async {
      await openCard(tester, withSsh());

      await move(tester, '198.51.100.8', '2000', keepMachine: true);

      expect(stored().hostName, '203.0.113.10');
      expect(dialledHost(), '198.51.100.8');
    });

    testWidgets('a machine left behind by an earlier move follows on its own', (
      tester,
    ) async {
      await openCard(tester, withSsh());
      await move(tester, '198.51.100.8', '2000', keepMachine: true);

      await move(tester, '198.51.100.8', '2000');

      expect(stored().hostName, '198.51.100.8');
    });

    testWidgets('an access handed out at the old address follows the machine', (
      tester,
    ) async {
      await openCard(tester, withSsh());
      final awg = stored().defaultContainer;
      if (awg == null) fail('no AmneziaWG container');
      const access = IssuedAccess(
        serverId: 'server-1',
        containerName: 'amnezia-awg',
        clientId: 'friend',
      );
      await container
          .read(issuedConfigsControllerProvider.notifier)
          .remember(access, awg);

      await move(tester, '198.51.100.8', '2000');

      final held = (await container.read(
        issuedConfigsControllerProvider.future,
      ))[access];
      expect(
        switch (held?.protocolConfig) {
          AwgProtocolConfig(:final clientConfig?) => (
            clientConfig.hostName,
            clientConfig.port,
          ),
          _ => null,
        },
        ('198.51.100.8', 55424),
      );
      expect(
        (await container.read(staleAccessesControllerProvider.future))
            .holds(access),
        isTrue,
      );
    });

    testWidgets('a pinned outbound address is named once the machine moves', (
      tester,
    ) async {
      await openCard(tester, withSsh());
      final server = stored();
      final awg = server.defaultContainer;
      if (awg == null) fail('no AmneziaWG container');
      await container
          .read(serversControllerProvider.notifier)
          .replace(
            server.withContainer(
              awg.withPatch(ServerPatchId.outboundAddress, {
                OutboundAddressPatch.addressKey: '203.0.113.11',
              }),
            ),
          );
      await tester.pumpAndSettle();

      await move(tester, '198.51.100.8', '2000');

      expect(toasts(), contains(l10n.serverEndpointOutboundPinned));
    });

    testWidgets('a port out of range is refused in place', (tester) async {
      await openCard(tester, amneziaServerJson());

      await move(tester, '198.51.100.8', '70000');

      expect(find.text(l10n.setupSettingsPortInvalid), findsOneWidget);
      expect(stored().hostName, '203.0.113.10');
      expect(askedAt('198.51.100.8'), isEmpty);
    });

    testWidgets('a server of a subscription is not offered it', (tester) async {
      await container.read(serversControllerProvider.future);
      await container
          .read(serversControllerProvider.notifier)
          .settleSubscription(
            const ServerGroup(
              id: 'provider',
              name: 'Provider',
              source: SubscriptionSource(url: 'https://panel.example/sub'),
            ),
            [decodeServer(id: 'sub-1', json: amneziaServerJson())],
          );
      await openCard(tester, xrayIssuedServerJson());
      container.read(routerProvider).go('${AppRoutes.serverDetails}?id=sub-1');
      await tester.pumpAndSettle();

      expect(find.text(l10n.serverEndpointTitle), findsNothing);
    });
  });

  group('the port of an entrance', () {
    const conf = '/opt/amnezia/awg/wg0.conf';

    Future<void> moveTo(WidgetTester tester, String port) async {
      await tester.tap(find.text(l10n.serverEntrancePortTitle));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.byType(TextField),
        ),
        port,
      );
      await tester.tap(find.text(l10n.commonApply));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    String? storedPort() => container
        .read(serversControllerProvider)
        .value!
        .servers
        .single
        .defaultContainer
        ?.protocolConfig
        .server[ConfigKeys.port]
        ?.toString();

    testWidgets('is not offered without SSH access', (tester) async {
      await openCard(tester, amneziaServerJson());

      expect(find.text(l10n.serverEntrancePortTitle), findsNothing);
    });

    testWidgets('a port taken on the machine is named and nothing moves', (
      tester,
    ) async {
      session.answer('lsof', stdout: 'nginx 700 root 3u IPv4 UDP *:2000\n');
      await openCard(tester, amneziaAdminServerJson());

      await moveTo(tester, '2000');

      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        contains(l10n.serverEntrancePortTaken(2000, 'nginx')),
      );
      expect(storedPort(), '55424');
    });

    testWidgets('moves once agreed and writes the new port down', (
      tester,
    ) async {
      session
        ..answer('od -An -v -tx1', stdout: ' 1f 8b 00 ff\n')
        ..containerFiles[conf] = '[Interface]\nListenPort = 55424\n';
      await openCard(tester, amneziaAdminServerJson());

      await moveTo(tester, '2000');
      await tester.tap(find.text(l10n.serverEntrancePortApply));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(storedPort(), '2000');
      expect(session.containerFiles[conf], contains('ListenPort = 2000'));
      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        contains(l10n.serverEntrancePortDone(2000)),
      );
    });
  });

  group('the rules a server offers', () {
    for (final (protocol, issued) in [
      ('AmneziaWG', amneziaServerJson()),
      ('XRay', xrayIssuedServerJson()),
    ]) {
      testWidgets('wait on the card of a key over $protocol', (tester) async {
        final only = readObjectList(issued, 'containers').first;
        await openCard(tester, {
          ...issued,
          'containers': [
            {
              ...only,
              managedRulesKey: encodeManagedRulesSource(amneziaDnsRulesSource),
            },
          ],
        });
        expect(find.text(l10n.managedRulesFromServer), findsNothing);

        await container
            .read(providerRulesControllerProvider.notifier)
            .offer(
              const ServerRuleSet('server-1').key,
              parseProviderRuleSet(
                '{"version":1,"rules":'
                '[{"kind":"zone","value":"ru","direction":"bypass"}]}',
              ),
            );
        await tester.pumpAndSettle();

        expect(find.text(l10n.managedRulesFromServer), findsOneWidget);
        expect(find.text(l10n.managedRulesWaiting), findsOneWidget);
      });
    }
  });

  group('the settings of a protocol', () {
    testWidgets('open for the server of the card, not the active one', (
      tester,
    ) async {
      await container.read(serversControllerProvider.future);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'server-0', json: amneziaServerJson()));
      await openCard(tester, amneziaServerJson());
      final card = container
          .read(serversControllerProvider)
          .value!
          .servers
          .firstWhere((server) => server.id != 'server-0');

      await tester.ensureVisible(find.text(l10n.serverDetailsProtocolSettings));
      await tester.tap(find.text(l10n.serverDetailsProtocolSettings));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.ancestor(
          of: find.text(l10n.protocolKeepAlive),
          matching: find.byType(AppTextField),
        ),
        '33',
      );
      await tester.tap(find.text(l10n.commonApply));
      await tester.pumpAndSettle();

      String? keepAlive(String id) => container
          .read(serversControllerProvider)
          .value!
          .servers
          .firstWhere((server) => server.id == id)
          .containers
          .single
          .protocolConfig
          .client['persistent_keep_alive']
          ?.toString();
      expect(keepAlive(card.id), '33');
      expect(keepAlive('server-0'), isNot('33'));
    });

    testWidgets('a WireGuard file has its own section with the subnet', (
      tester,
    ) async {
      final imported = switch (importConfigFromText(wireGuardConf)) {
        Success(:final value) => value.server,
        Failure(:final failure) => fail('expected a server, got $failure'),
      };
      await openCard(tester, encodeServer(imported));

      expect(find.text('WireGuard'), findsWidgets);
      expect(find.text(l10n.protocolTunnelSubnet), findsOneWidget);
      expect(find.text(l10n.serverDetailsProtocolSettings), findsOneWidget);
    });
  });

  group('an XRay server that drops AmneziaDNS', () {
    const xray = 'amnezia-xray\tUp 2 hours\t0.0.0.0:443->443/tcp\n';
    const dns = 'amnezia-dns\tUp 2 hours\t53/udp\n';
    const freedomOnly = '{"outbounds":[{"protocol":"freedom"}]}\n';

    Map<String, Object?> selfHosted() => xrayIssuedServerJson()
      ..['userName'] = 'root'
      ..['password'] = 'secret';

    Iterable<String> restarts() => session.detachedScripts.where(
      (script) => script.contains('docker restart'),
    );

    testWidgets('is said, and fixed only once the owner agrees', (
      tester,
    ) async {
      session
        ..answer('docker ps -a', stdout: '$xray$dns')
        ..containerFiles[xrayContainerPaths.config] = freedomOnly;
      await openCard(tester, selfHosted());

      expect(find.text(l10n.serverXrayDnsBlocked), findsOneWidget);

      await tester.ensureVisible(
        find.widgetWithText(AppButton, l10n.serverXrayDnsFix),
      );
      await tester.tap(find.widgetWithText(AppButton, l10n.serverXrayDnsFix));
      await tester.pumpAndSettle();
      expect(find.text(l10n.serverXrayDnsFixMessage), findsOneWidget);
      expect(restarts(), isEmpty);

      await tester.tap(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.text(l10n.serverXrayDnsFix),
        ),
      );
      await tester.pumpAndSettle();

      expect(restarts(), isNotEmpty);
      expect(
        session.containerFiles[xrayContainerPaths.config],
        contains('172.29.172.254'),
      );
      expect(find.text(l10n.serverXrayDnsBlocked), findsNothing);
    });

    testWidgets('says nothing where AmneziaDNS is not installed', (
      tester,
    ) async {
      session
        ..answer('docker ps -a', stdout: xray)
        ..containerFiles[xrayContainerPaths.config] = freedomOnly;
      await openCard(tester, selfHosted());

      expect(find.text(l10n.serverXrayDnsBlocked), findsNothing);
    });
  });

  testWidgets('a dead REALITY site is said, and leads to the settings', (
    tester,
  ) async {
    session
      ..answer(
        'docker ps -a',
        stdout: 'amnezia-xray\tUp 2 hours\t0.0.0.0:443->443/tcp\n',
      )
      ..answer('reality_probe', stdout: 'reality_probe=refused\n')
      ..answer('reality_site', stdout: 'reality_site=www.samsung.com\n')
      ..containerFiles[xrayContainerPaths.config] = jsonEncode({
        'inbounds': [
          {
            'protocol': 'vless',
            'streamSettings': {
              'security': 'reality',
              'realitySettings': {'dest': 'gone.example.org:443'},
            },
          },
        ],
      });
    await openCard(
      tester,
      xrayIssuedServerJson()
        ..['userName'] = 'root'
        ..['password'] = 'secret',
    );

    expect(find.text(l10n.serverXrayDeadSite), findsOneWidget);
    expect(find.text('gone.example.org'), findsWidgets);

    final choose = find.widgetWithText(
      AppButton,
      l10n.serverXrayDeadSiteAction,
    );
    await tester.ensureVisible(choose);
    await tester.tap(choose);
    await tester.pumpAndSettle();

    expect(find.byType(XraySettingsScreen), findsOneWidget);
  });

  group('the upkeep of a machine', () {
    const hook = 'sudo sh /opt/verqis/host-patches/00-host-tuning.sh';
    const reboot = 'sudo reboot';

    Map<String, Object?> selfHosted() => xrayIssuedServerJson()
      ..['userName'] = 'root'
      ..['password'] = 'secret';

    Future<List<String>> tune(WidgetTester tester) async {
      final shown = <String>[];
      container.listen(
        toastQueueProvider,
        (_, next) => shown.addAll(next.visible.map((toast) => toast.title)),
      );
      await openMachine(tester, selfHosted());
      await holdAction(tester, l10n.serverHostTuning);
      await tester.pumpAndSettle();
      return shown;
    }

    testWidgets('NixOS, once the scan names it, offers no package update', (
      tester,
    ) async {
      session.answer(hostKindCommand, stdout: 'host=nixos\n');
      await openMachine(tester, selfHosted());

      expect(find.text(l10n.serverUpdatePackages), findsNothing);
      expect(find.text(l10n.serverHostTuning), findsOneWidget);
    });

    testWidgets('FreeBSD, with no Docker for the agent, offers no tuning', (
      tester,
    ) async {
      session.system = HostSystem.freeBsd;
      await openMachine(tester, selfHosted());

      expect(find.text(l10n.serverHostTuning), findsNothing);
      expect(find.text(l10n.serverUpdatePackages), findsOneWidget);
    });

    testWidgets('the tuning asked for is written, run and said', (
      tester,
    ) async {
      final shown = await tune(tester);

      expect(session.commands, contains(hook));
      expect(shown, contains(l10n.serverHostTuningDone));
    });

    testWidgets('is open while the tunnel runs into this machine', (
      tester,
    ) async {
      await openCard(tester, selfHosted());
      container.read(connectionStateControllerProvider);
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'server-1'),
      );
      await tester.pumpAndSettle();

      await holdAction(tester, l10n.serverReboot);
      await tester.pumpAndSettle();
      expect(session.commands, contains(reboot));

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('a hook the machine refused in part is a warning', (
      tester,
    ) async {
      session.answer(hook, exitCode: 1);
      final shown = await tune(tester);

      expect(shown, contains(l10n.serverHostTuningPartial));
      expect(shown, isNot(contains(l10n.serverHostTuningDone)));
    });

    testWidgets('a tap does not reboot or clear, a hold does', (tester) async {
      await openCard(tester, selfHosted());
      final rebootButton = find.widgetWithText(
        AppHoldButton,
        l10n.serverReboot,
      );
      await tester.ensureVisible(rebootButton);
      await tester.tap(rebootButton);
      await tester.pumpAndSettle();

      expect(session.commands, isNot(contains(reboot)));
      expect(find.byType(AppDialog), findsNothing);

      await holdAction(tester, l10n.serverReboot);
      await tester.pumpAndSettle();
      expect(session.commands, contains(reboot));

      await holdAction(tester, l10n.serverClear);
      await tester.pumpAndSettle();
      expect(session.scripts.join('\n'), contains('docker rm'));
    });

    testWidgets('a hold let go early leaves the machine alone', (tester) async {
      await openCard(tester, selfHosted());

      await holdAction(
        tester,
        l10n.serverClear,
        duration: AppHoldButton.holdDuration ~/ 2,
      );
      await tester.pumpAndSettle();

      expect(session.scripts.join('\n'), isNot(contains('docker rm')));
      expect(find.text(l10n.commonHoldToConfirm), findsOneWidget);
    });
  });

  group('the keys of the tunnel', () {
    Finder well(String detail) => find.ancestor(
      of: find.text(detail),
      matching: find.byType(AppStageWell),
    );
    Finder within(String detail, Finder finder) =>
        find.descendant(of: well(detail), matching: finder);

    testWidgets('the secrets stand covered, are copied so, and the eye shows '
        'them', (tester) async {
      final handle = tester.ensureSemantics();
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await openCard(tester, amneziaServerJson());
      await unfoldKeys(tester);

      expect(find.text(serverPublicKey), findsOneWidget);
      expect(find.text(clientPrivateKey), findsNothing);
      expect(
        find.semantics.byLabel(RegExp(RegExp.escape(clientPrivateKey))),
        findsNothing,
      );
      final key = l10n.serverDetailsClientKey;
      await tester.ensureVisible(well(key));
      await tester.tap(within(key, find.textContaining('•')));
      await tester.pump();

      expect(copied, clientPrivateKey);
      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        contains(l10n.commonCopied),
      );

      await tester.tap(within(key, find.byTooltip(l10n.commonReveal)));
      await tester.pump();
      expect(find.text(clientPrivateKey), findsOneWidget);

      await tester.tap(within(key, find.byTooltip(l10n.commonHide)));
      await tester.pump();
      expect(find.text(clientPrivateKey), findsNothing);
      handle.dispose();
    });

    testWidgets('under the streamer mode the public key and a secret are each '
        'shown by their eye', (tester) async {
      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await openCard(tester, amneziaServerJson());
      await unfoldKeys(tester);

      expect(find.text(clientPrivateKey), findsNothing);
      expect(find.text(serverPublicKey), findsNothing);
      expect(find.text('203.0.113.10:55424'), findsNothing);

      final eye = within(
        l10n.serverDetailsServerKey,
        find.byTooltip(l10n.commonReveal),
      );
      await tester.ensureVisible(eye);
      await tester.tap(eye);
      await tester.pump();
      expect(find.text(serverPublicKey), findsOneWidget);

      final key = l10n.serverDetailsClientKey;
      await tester.tap(within(key, find.byTooltip(l10n.commonReveal)));
      await tester.pump();
      expect(find.text(clientPrivateKey), findsOneWidget);
    });
  });

  group('removing a protocol from the server', () {
    Map<String, Object?> selfHosted(Map<String, Object?> json) => json
      ..['userName'] = 'root'
      ..['password'] = 'secret';

    Finder removal() =>
        find.widgetWithText(AppListTile, l10n.serverRemoveProtocol);

    Server server() =>
        container.read(serversControllerProvider).value!.servers.single;

    List<bool> offered(WidgetTester tester) => [
      for (final tile in tester.widgetList<AppListTile>(removal()))
        tile.onTap != null,
    ];

    testWidgets('is offered for every protocol, one this app cannot raise '
        'too', (tester) async {
      final json = selfHosted(twoContainerServerJson());
      (json['containers']! as List).add(
        (openVpnServerJson()['containers']! as List).first,
      );
      await openCard(tester, json);

      expect(offered(tester), [true, true, true]);
    });

    testWidgets('is not offered without SSH access', (tester) async {
      await openCard(tester, twoContainerServerJson());

      expect(removal(), findsNothing);
    });

    testWidgets('is refused for a protocol another server goes through, and '
        'says which', (tester) async {
      await container.read(serversControllerProvider.future);
      final exit = decodeServer(
        id: 'exit',
        json: amneziaServerJson(name: 'Tallinn'),
      );
      await container
          .read(serversControllerProvider.notifier)
          .add(
            exit.withContainer(
              exit.containers.single.copyWith(
                clientEntry: const ClientEntry(
                  serverId: 'server-1',
                  container: 'amnezia-xray',
                ),
              ),
            ),
          );
      await openCard(tester, selfHosted(twoContainerServerJson()));

      expect(offered(tester), [true, false]);
      expect(
        find.text(
          l10n.serverRemoveProtocolInUse(
            l10n.serverProtocolUsedAsClientEntry('Tallinn'),
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('is refused for the protocol the tunnel runs through, not '
        'for its neighbour', (tester) async {
      await openCard(tester, selfHosted(twoContainerServerJson()));
      container.read(connectionStateControllerProvider);
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(
          serverId: 'server-1',
          container: 'amnezia-awg',
        ),
      );
      await tester.pumpAndSettle();

      expect(offered(tester), [false, true]);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('the last one leaves the server in the list with nothing to '
        'connect through', (tester) async {
      final shown = <String>[];
      container.listen(
        toastQueueProvider,
        (_, next) => shown.addAll(next.visible.map((toast) => toast.title)),
      );
      await openCard(tester, selfHosted(amneziaServerJson()));

      await tester.ensureVisible(removal());
      await tester.tap(removal());
      await tester.pumpAndSettle();
      expect(server().tunnelContainers, isNotEmpty);
      await holdAction(tester, l10n.serverRemoveProtocol);
      await tester.pumpAndSettle();

      expect(server().tunnelContainers, isEmpty);
      expect(server().defaultContainerName, isNull);
      expect(session.scripts.join('\n'), contains('docker rm -fv amnezia-awg'));
      expect(shown, contains(l10n.serverProtocolRemoved));
      expect(removal(), findsNothing);
    });
  });

  testWidgets('the streamer mode covers the profile of a server', (
    tester,
  ) async {
    await container
        .read(profilesEnabledControllerProvider.notifier)
        .set(enabled: true);
    final profiles = container.read(
      settingsProfilesControllerProvider.notifier,
    );
    await container.read(settingsProfilesControllerProvider.future);
    final created = switch (await profiles.create('Travel')) {
      Success(:final value) => value,
      Failure(:final failure) => fail('$failure'),
    };
    await openCard(
      tester,
      amneziaServerJson(name: 'Office')
        ..['userName'] = 'root'
        ..['password'] = 'secret',
    );
    final server = container
        .read(serversControllerProvider)
        .requireValue
        .servers
        .first;
    await profiles.assignServer(server.id, created.id);
    await tester.pumpAndSettle();
    final row = find.text(l10n.settingsProfileMenu);
    await tester.ensureVisible(row);
    expect(find.text('Travel'), findsOneWidget);

    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setCategories({
      PrivacyCategory.groupNames,
      PrivacyCategory.names,
    });
    await privacy.setEnabled(enabled: true);
    await tester.pumpAndSettle();
    expect(find.text('Travel'), findsNothing);

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp('Travel|Office')), findsNothing);
  });
}

/// Every container comes up: the guard is not what these tests are about.
final class _ReadyGuard implements RebuildGuard {
  @override
  Future<void> recover(SshSession session, String containerName) async {}

  @override
  Future<bool> keep(SshSession session, String containerName) async => true;

  @override
  Future<GiveBack> giveBack(SshSession session, String containerName) async =>
      GiveBack.returned;

  @override
  Future<bool> ready(SshSession session, String containerName) async => true;

  @override
  Future<bool> settle(SshSession session, String containerName) async => true;

  @override
  Future<void> release(SshSession session, String containerName) async {}
}
