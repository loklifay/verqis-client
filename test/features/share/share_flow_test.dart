import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/key_bound_rules_codec.dart';
import 'package:verqis_client/data/config/managed_rules_codec.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/managed_rules_dns.dart';
import 'package:verqis_client/data/install/patches/key_expiry_patch.dart';
import 'package:verqis_client/data/share/issued_configs.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/domain/traffic/managed_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/share/key_rules_providers.dart';
import 'package:verqis_client/features/share/share_providers.dart';
import 'package:verqis_client/features/share/share_result_view.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

Map<String, Object?> _selfHosted() {
  final json = amneziaServerJson(name: 'Мой сервер');
  json['userName'] = 'root';
  json['password'] = 'secret';
  return json;
}

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late FakeFileExchange files;
  late FakeSshSession session;
  late InMemorySecureStore knownHosts;
  late ProviderContainer container;
  late int connections;
  late Completer<void> answered;

  /// [shaped] stands for what this device keeps about its own server.
  Future<void> seed(
    Map<String, Object?> json, {
    Server Function(Server server)? shaped,
  }) async {
    final read = decodeServer(id: 'server-1', json: json);
    final server = shaped == null ? read : shaped(read);
    await store.save(<String, Object?>{
      StorageKeys.serversList: <Object?>[
        encodeServer(
          server,
          includeCredentials: true,
          includeLocalState: shaped != null,
        ),
      ],
      StorageKeys.defaultServerId: server.id,
    });
    store.saves = 0;
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    files = FakeFileExchange();
    session = FakeSshSession()
      ..answer(
        'docker ps -a',
        stdout:
            'amnezia-awg\tUp 3 hours\t0.0.0.0:55424->55424/udp\n'
            'amnezia-xray\tUp 3 hours\t0.0.0.0:443->443/tcp\n'
            'amnezia-ssxray\tUp 3 hours\t0.0.0.0:8585->8585/tcp\n',
      );
    knownHosts = InMemorySecureStore();
    connections = 0;
    answered = Completer<void>()..complete();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store, knownHosts: knownHosts).overrides,
        fileExchangeProvider.overrideWithValue(files),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          checkHostKey,
        }) async {
          connections++;
          await answered.future;
          return session;
        }),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1200, 1600),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  /// Real event-loop turns: issuing reads assets, makes a key pair, talks SSH.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    await tester.pump();
  }

  Future<void> openShare(WidgetTester tester) async {
    container.read(routerProvider).go(AppRoutes.share);
    await settle(tester);
  }

  Future<void> tapButton(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(AppButton, label).first);
    await settle(tester);
  }

  Future<void> tapSquare(WidgetTester tester, String label) async {
    await tester.tap(find.bySemanticsLabel(label).first);
    await settle(tester);
  }

  testWidgets('with no servers the screen says so instead of failing', (
    tester,
  ) async {
    await pumpApp(tester);
    await openShare(tester);

    expect(find.text('No servers'), findsOneWidget);
  });

  testWidgets('an imported config is handed over without touching a server', (
    tester,
  ) async {
    await seed(amneziaServerJson(name: 'Чужой сервер'));
    await pumpApp(tester);
    await openShare(tester);

    expect(find.text('Access name'), findsNothing);
    await tapButton(tester, 'Share');

    expect(connections, 0);
    expect(find.text('Access ready'), findsOneWidget);
    expect(find.textContaining('vpn://'), findsOneWidget);
  });

  testWidgets('the server is picked inside its group, as the list keeps it', (
    tester,
  ) async {
    await seed(amneziaServerJson(name: 'Чужой сервер'));
    await pumpApp(tester);
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(
      decodeServer(
        id: 'grouped',
        json: amneziaServerJson(name: 'В группе'),
      ),
    );
    await servers.createGroup('Europe', serverId: 'grouped');
    await servers.activate('server-1');
    await openShare(tester);

    await tester.tap(find.widgetWithText(AppStageWell, 'Server'));
    await settle(tester);
    expect(find.text('Europe'), findsOneWidget);
    expect(find.text('В группе'), findsNothing);

    await tester.tap(find.text('Europe'));
    await settle(tester);
    await tester.tap(find.text('В группе'));
    await settle(tester);

    expect(find.text('Europe'), findsNothing);
    expect(find.widgetWithText(AppStageWell, 'В группе'), findsOneWidget);
  });

  /// One access per file: a second `Isolate.run` in one file never completes.
  testWidgets('sharing a self-hosted server issues an access and records it', (
    tester,
  ) async {
    await seed(_selfHosted());
    session.containerFiles['/opt/amnezia/awg/wg0.conf'] =
        '[Interface]\nListenPort = 55424\n';
    session.containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'] =
        serverPublicKey;
    session.containerFiles['/opt/amnezia/awg/wireguard_psk.key'] = presharedKey;
    // The deadline needs something to run it after a reboot, or it is refused.
    session.answer('command -v systemctl', stdout: '/usr/bin/systemctl');

    await pumpApp(tester);
    await openShare(tester);

    await tester.enterText(find.byType(TextField).first, 'Ноутбук Ани');
    await tester.pump();
    // Left empty, the second field is the first one reduced to a host label.
    expect(find.text('ноутбук-ани.internal'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(1), 'laptop');
    await tester.pump();

    await tester.tap(find.text('Deadline'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('In a week'));
    await tester.pumpAndSettle();

    await tapButton(tester, 'Share');
    await settle(tester);

    // Issuing opens its own session, the sweeping patch shares one.
    expect(connections, 2);
    expect(find.text('Access ready'), findsOneWidget);

    final hint = find.text(
      'The file always holds the full key',
      skipOffstage: false,
    );
    await tester.ensureVisible(hint);
    await settle(tester);
    await tapSquare(tester, 'Save to file');
    final whole = files.saved.single.text;
    expect(find.text(whole), findsNothing);
    await tester.tap(find.text('Full'));
    await settle(tester);
    expect(find.text(whole), findsOneWidget);

    final table = session.containerFiles['/opt/amnezia/awg/clientsTable'];
    expect(table, isNotNull);
    final issued = parseClientsTable(table!).single;
    expect(issued.name, 'Ноутбук Ани');
    expect(issued.deviceName, 'laptop');
    expect(issued.expiresAt, isNotNull);
    expect(
      session.containerFiles[KeyExpiryPatch.schedulePath],
      contains(issued.clientId),
    );
  });

  testWidgets('a key can be made to carry both ways into a server', (
    tester,
  ) async {
    await seed(twoContainerServerJson(name: 'Чужой сервер'));
    await pumpApp(tester);
    await openShare(tester);

    expect(find.text('AmneziaWG'), findsWidgets);

    await tester.tap(find.text('Protocol'));
    await settle(tester);
    await tester.tap(find.widgetWithText(AppListTile, 'VLESS · REALITY'));
    await settle(tester);
    await tester.tap(find.byIcon(AppIcons.close).last);
    await settle(tester);

    // A protocol's own file holds one protocol, so the format choice goes.
    expect(find.text('AmneziaWG · VLESS · REALITY'), findsOneWidget);

    await tester.tap(find.widgetWithText(AppStageWell, 'Format'));
    await settle(tester);
    expect(find.text('For the Amnezia app'), findsWidgets);
    expect(find.text('Native format'), findsNothing);
    await tester.tap(find.text('For the Amnezia app').last);
    await settle(tester);

    await tapButton(tester, 'Share');

    final payload = container.read(shareControllerProvider).value!;
    final document = jsonDecode(
      utf8.decode(decodeVpnLink(payload.text)!),
    ) as Map<String, Object?>;
    expect(
      [
        for (final entry in document['containers']! as List)
          (entry as Map<String, Object?>)['container'],
      ],
      ['amnezia-awg', 'amnezia-xray'],
    );
    expect(document['defaultContainer'], 'amnezia-awg');
  });

  testWidgets('each well of the new access opens its own choice', (
    tester,
  ) async {
    await seed(twoContainerServerJson(name: 'Чужой сервер'));
    await pumpApp(tester);
    await openShare(tester);

    // One server and one format to pick from: those wells lead nowhere.
    for (final label in ['Server', 'Format']) {
      expect(
        tester
            .widget<AppStageWell>(find.widgetWithText(AppStageWell, label))
            .onTap,
        isNull,
      );
    }

    await tester.tap(find.widgetWithText(AppStageWell, 'Protocol'));
    await settle(tester);
    expect(find.byType(AppCheckboxTile), findsNWidgets(2));
    await tester.tap(find.byIcon(AppIcons.close).last);
    await settle(tester);

    await tester.tap(find.widgetWithText(AppStageWell, 'Key rules'));
    await settle(tester);
    expect(find.text('Set by'), findsOneWidget);
  });

  testWidgets('the issued access is shown in place, brought into view', (
    tester,
  ) async {
    await seed(amneziaServerJson(name: 'Чужой сервер'));
    await pumpApp(tester, size: const Size(360, 640));
    await openShare(tester);

    await tester.ensureVisible(find.widgetWithText(AppButton, 'Share'));
    await tapButton(tester, 'Share');

    expect(find.byType(BottomSheet), findsNothing);
    final result = find.byType(ShareResultView);
    expect(result, findsOneWidget);
    // Scrolled up to the top half, so the code is on screen at once.
    expect(tester.getRect(result).top, lessThan(320));

    await tester.ensureVisible(find.widgetWithText(AppButton, 'Close'));
    await tapButton(tester, 'Close');
    expect(find.byType(ShareResultView), findsNothing);
  });

  testWidgets('full access goes only after a full hold', (tester) async {
    await seed(_selfHosted());
    await pumpApp(tester);
    await openShare(tester);

    final hold = find.widgetWithText(AppHoldButton, 'Share full access');
    await tester.ensureVisible(hold);
    await tester.holdToConfirm(hold, duration: AppHoldButton.holdDuration ~/ 3);
    await settle(tester);
    expect(find.text('Access ready'), findsNothing);

    await tester.holdToConfirm(hold);
    await settle(tester);
    expect(find.text('Access ready'), findsOneWidget);
  });

  testWidgets('the sweep hour scrolls on a phone instead of overflowing', (
    tester,
  ) async {
    final json = xrayIssuedServerJson();
    json['userName'] = 'root';
    json['password'] = 'secret';
    await seed(json);
    session.containerFiles['/opt/amnezia/xray/clientsTable'] = jsonEncode([
      {
        'clientId': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
        'userData': {
          'clientName': 'Телефон',
          'expiresAt': DateTime.now()
              .toUtc()
              .add(const Duration(days: 7))
              .toIso8601String(),
        },
      },
    ]);

    await pumpApp(tester, size: const Size(360, 640));
    await openShare(tester);
    await tester.tap(find.text('Users'));
    await settle(tester);
    final strip = find.bySemanticsLabel('Details and statistics').first;
    await tester.ensureVisible(strip);
    await tester.tap(strip);
    await settle(tester);
    final hour = find.text('Sweep hour');
    await tester.ensureVisible(hour);
    await tester.tap(hour);
    await settle(tester);

    expect(tester.takeException(), isNull);
    final last = find.text('23:00');
    await tester.scrollUntilVisible(
      last,
      100,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(tester.getRect(last).bottom, lessThanOrEqualTo(640));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the produced config is saved and sent as one file', (
    tester,
  ) async {
    await seed(amneziaServerJson(name: 'Чужой сервер'));
    await pumpApp(tester);
    await openShare(tester);

    await tapButton(tester, 'Share');

    await tapSquare(tester, 'Save to file');
    await tapSquare(tester, 'Send');

    expect(files.saved.single.fileName, 'Чужой сервер.vpn');
    expect(files.sentFiles.single.text, startsWith('vpn://'));
  });

  testWidgets('an XRay server goes as a link that names what it leaves out', (
    tester,
  ) async {
    final document = xrayDocument()
      ..['routing'] = <String, Object?>{'rules': <Object?>[]};
    await seed(xrayIssuedServerJson(document: document));
    await pumpApp(tester);
    await openShare(tester);

    await tester.tap(find.widgetWithText(AppStageWell, 'Format'));
    await settle(tester);
    expect(
      find.text(
        'Won’t fit in the link: routing. The native format keeps everything',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Link'));
    await settle(tester);
    await tapButton(tester, 'Share');

    expect(find.textContaining('vless://'), findsOneWidget);
    expect(find.text('Left out of the link: routing'), findsOneWidget);
  });

  testWidgets('the users tab explains itself on an imported config', (
    tester,
  ) async {
    await seed(amneziaServerJson(name: 'Чужой сервер'));
    await pumpApp(tester);
    await openShare(tester);

    await tester.tap(find.text('Users'));
    await settle(tester);

    expect(find.text('No server access'), findsOneWidget);
    expect(connections, 0);
  });

  testWidgets('the issued accesses of a self-hosted server are listed', (
    tester,
  ) async {
    await seed(_selfHosted());
    session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode([
      {
        'clientId': serverPublicKey,
        'userData': {'clientName': 'Телефон'},
      },
    ]);

    await pumpApp(tester);
    await openShare(tester);

    await tester.tap(find.text('Users'));
    await settle(tester);

    expect(find.text('Телефон'), findsOneWidget);
    expect(find.bySemanticsLabel('Revoke'), findsOneWidget);
    // A WireGuard peer's private key was handed over once and kept nowhere.
    expect(find.bySemanticsLabel('Copy link'), findsNothing);
  });

  testWidgets('a window with room lists the accesses beside the form', (
    tester,
  ) async {
    await seed(_selfHosted());
    session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode([
      {
        'clientId': serverPublicKey,
        'userData': {'clientName': 'Телефон'},
      },
    ]);

    await pumpApp(tester, size: const Size(2560, 1600));
    await openShare(tester);

    expect(find.text('Телефон'), findsOneWidget);
    expect(
      tester.getRect(find.text('Телефон')).left,
      greaterThan(
        tester.getRect(find.widgetWithText(AppButton, 'Share')).right,
      ),
    );
  });

  testWidgets('an XRay access can be handed over a second time', (
    tester,
  ) async {
    final json = xrayIssuedServerJson();
    json['userName'] = 'root';
    json['password'] = 'secret';
    await seed(json);
    session.containerFiles['/opt/amnezia/xray/clientsTable'] = jsonEncode([
      {
        'clientId': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
        'userData': {'clientName': 'Телефон'},
      },
    ]);

    await pumpApp(tester);
    await openShare(tester);

    await tester.tap(find.text('Users'));
    await settle(tester);

    expect(find.bySemanticsLabel('Copy link'), findsOneWidget);
  });

  testWidgets('a name already issued is offered again instead of twice', (
    tester,
  ) async {
    final json = xrayIssuedServerJson();
    json['userName'] = 'root';
    json['password'] = 'secret';
    await seed(json);
    const table = '/opt/amnezia/xray/clientsTable';
    session.containerFiles[table] = jsonEncode([
      {
        'clientId': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
        'userData': {'clientName': 'Телефон'},
      },
    ]);

    await pumpApp(tester);
    await openShare(tester);

    await tester.enterText(find.byType(TextField).first, 'Телефон');
    await tester.pump();
    await tapButton(tester, 'Share');

    expect(
      find.text('An access with this name has already been issued'),
      findsOneWidget,
    );
    expect(parseClientsTable(session.containerFiles[table]!), hasLength(1));

    await tapButton(tester, 'Send it again');

    expect(find.text('Access ready'), findsOneWidget);
    expect(parseClientsTable(session.containerFiles[table]!), hasLength(1));
    final document = jsonDecode(
      utf8.decode(
        decodeVpnLink(container.read(shareControllerProvider).value!.text)!,
      ),
    ) as Map<String, Object?>;
    expect(document['description'], endsWith(' · Телефон'));
  });

  group('a name already issued on several protocols', () {
    const awgTable = '/opt/amnezia/awg/clientsTable';
    const xrayTable = '/opt/amnezia/xray/clientsTable';
    const uuid = '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31';
    const taken = 'An access with this name has already been issued';

    /// The AmneziaWG access is one this device keeps, the XRay one is its own.
    Future<void> seedBoth({
      Map<String, Object?> xrayMarks = const {},
      String xrayName = 'Phone',
      String xrayClient = uuid,
    }) async {
      final json = twoContainerServerJson(name: 'VPS')
        ..['userName'] = 'root'
        ..['password'] = 'secret';
      await seed(json);
      final server = (await container.read(serversControllerProvider.future))
          .servers
          .single;
      await container
          .read(issuedConfigsControllerProvider.notifier)
          .remember(
            IssuedAccess(
              serverId: server.id,
              containerName: 'amnezia-awg',
              clientId: 'peer-1',
            ),
            server.containers.first,
          );
      session
        ..containerFiles[awgTable] = jsonEncode([
          {
            'clientId': 'peer-1',
            'userData': {'clientName': 'Phone'},
          },
        ])
        ..containerFiles[xrayTable] = jsonEncode([
          {
            'clientId': xrayClient,
            'userData': {'clientName': xrayName, ...xrayMarks},
          },
        ]);
    }

    Future<void> tickXray(WidgetTester tester) async {
      await tester.tap(find.text('Protocol'));
      await settle(tester);
      await tester.tap(find.widgetWithText(AppListTile, 'VLESS · REALITY'));
      await settle(tester);
      await tester.tap(find.byIcon(AppIcons.close).last);
      await settle(tester);
    }

    Future<void> addSecond() async {
      final servers = container.read(serversControllerProvider.notifier);
      await servers.add(
        decodeServer(
          id: 'server-2',
          json: twoContainerServerJson(name: 'Second')
            ..['userName'] = 'root'
            ..['password'] = 'secret',
        ),
      );
      await servers.activate(
        container.read(serversControllerProvider).value!.servers.first.id,
      );
    }

    Future<void> pickSecond(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(AppStageWell, 'Server'));
      await settle(tester);
      await tester.tap(find.text('Second').last);
      await settle(tester);
    }

    Future<void> askFor(WidgetTester tester, String name) async {
      await tester.enterText(find.byType(TextField).first, name);
      await tester.pump();
      await tapButton(tester, 'Share');
    }

    testWidgets('goes again as one key, with nothing issued', (tester) async {
      await seedBoth();
      await pumpApp(tester);
      await openShare(tester);
      await tickXray(tester);

      await askFor(tester, 'Phone');
      expect(find.text(taken), findsOneWidget);
      await tapButton(tester, 'Send it again');

      final document = jsonDecode(
        utf8.decode(
          decodeVpnLink(container.read(shareControllerProvider).value!.text)!,
        ),
      ) as Map<String, Object?>;
      expect(
        [
          for (final entry in document['containers']! as List)
            (entry as Map<String, Object?>)['container'],
        ],
        ['amnezia-awg', 'amnezia-xray'],
      );
      expect(document['description'], 'VPS · Phone');
      for (final table in [awgTable, xrayTable]) {
        expect(parseClientsTable(session.containerFiles[table]!), hasLength(1));
      }
    });

    testWidgets('is not offered while one of them lacks it', (tester) async {
      await seedBoth(xrayName: 'Laptop');
      await pumpApp(tester);
      await openShare(tester);
      await tickXray(tester);

      await askFor(tester, 'Phone');

      expect(find.text(taken), findsOneWidget);
      expect(find.text('Send it again'), findsNothing);
    });

    testWidgets('is not offered while one of them is paused', (tester) async {
      await seedBoth(xrayMarks: {'paused': true});
      await pumpApp(tester);
      await openShare(tester);
      await tickXray(tester);

      await askFor(tester, 'Phone');

      expect(find.text(taken), findsOneWidget);
      expect(find.text('Send it again'), findsNothing);
    });

    testWidgets('is forgotten once the protocols change', (tester) async {
      await seedBoth();
      await pumpApp(tester);
      await openShare(tester);

      await askFor(tester, 'Phone');
      expect(find.text('Send it again'), findsOneWidget);
      await tickXray(tester);

      expect(find.text(taken), findsNothing);
      expect(find.text('Send it again'), findsNothing);
    });

    testWidgets('is forgotten once the server changes', (tester) async {
      await seedBoth();
      await pumpApp(tester);
      await addSecond();
      await openShare(tester);

      await askFor(tester, 'Phone');
      expect(find.text('Send it again'), findsOneWidget);
      await pickSecond(tester);

      expect(find.widgetWithText(AppStageWell, 'Second'), findsOneWidget);
      expect(find.text(taken), findsNothing);
      expect(find.text('Send it again'), findsNothing);
    });

    testWidgets('goes to no other server picked while it was rebuilt', (
      tester,
    ) async {
      await seedBoth(xrayClient: 'someone');
      session
        ..containerFiles['/opt/amnezia/xray/xray_public.key'] = 'public\n'
        ..containerFiles['/opt/amnezia/xray/xray_short_id.key'] = 'a1b2c3d4\n';
      await pumpApp(tester);
      await addSecond();
      await openShare(tester);
      await tickXray(tester);
      await askFor(tester, 'Phone');
      answered = Completer<void>();

      await tapButton(tester, 'Send it again');
      await pickSecond(tester);
      answered.complete();
      await settle(tester);

      expect(container.read(shareControllerProvider).value, isNotNull);
      expect(find.text('Access ready'), findsNothing);
    });

    testWidgets('is not said of protocols picked while it was asked', (
      tester,
    ) async {
      await seedBoth();
      await pumpApp(tester);
      await openShare(tester);
      answered = Completer<void>();

      await askFor(tester, 'Phone');
      await tickXray(tester);
      answered.complete();
      await settle(tester);

      expect(container.read(shareControllerProvider).isLoading, isFalse);
      expect(find.text(taken), findsNothing);
      expect(find.text('Send it again'), findsNothing);
    });
  });

  testWidgets('an XRay container takes limits like any other', (tester) async {
    final json = xrayIssuedServerJson();
    json['userName'] = 'root';
    json['password'] = 'secret';
    await seed(json);
    session.containerFiles['/opt/amnezia/xray/clientsTable'] = jsonEncode([
      {
        'clientId': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
        'userData': {'clientName': 'Телефон'},
      },
    ]);

    await pumpApp(tester);
    await openShare(tester);
    await tester.tap(find.text('Users'));
    await settle(tester);

    expect(
      find.textContaining('have no expiry, quota or speed limit'),
      findsNothing,
    );
    expect(find.text('Телефон'), findsOneWidget);
  });

  testWidgets('a Shadowsocks container says why its accesses take no limits', (
    tester,
  ) async {
    final json = xrayIssuedServerJson();
    final container = (json['containers']! as List).single as Map;
    container['container'] = 'amnezia-ssxray';
    container['ssxray'] = container.remove('xray');
    json['defaultContainer'] = 'amnezia-ssxray';
    json['userName'] = 'root';
    json['password'] = 'secret';
    await seed(json);
    session.containerFiles['/opt/amnezia/ssxray/clientsTable'] = jsonEncode([
      {
        'clientId': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
        'userData': {'clientName': 'Телефон'},
      },
    ]);

    await pumpApp(tester);
    await openShare(tester);
    await tester.tap(find.text('Users'));
    await settle(tester);

    expect(
      find.textContaining('have no expiry, quota or speed limit'),
      findsOneWidget,
    );
    expect(find.text('Quota'), findsNothing);
  });

  testWidgets('revoking takes a full hold and then removes the access', (
    tester,
  ) async {
    await seed(_selfHosted());
    session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode([
      {
        'clientId': serverPublicKey,
        'userData': {'clientName': 'Телефон'},
      },
    ]);
    session.containerFiles['/opt/amnezia/awg/wg0.conf'] =
        '[Interface]\nListenPort = 55424\n\n[Peer]\nPublicKey = $serverPublicKey\n';

    await pumpApp(tester);
    await openShare(tester);
    await tester.tap(find.text('Users'));
    await settle(tester);

    await tester.tap(find.bySemanticsLabel('Revoke').first);
    await settle(tester);
    final hold = find.widgetWithText(AppHoldButton, 'Revoke');
    await tester.ensureVisible(hold);
    await tester.holdToConfirm(hold, duration: AppHoldButton.holdDuration ~/ 3);
    await settle(tester);
    expect(find.text('Телефон'), findsOneWidget);
    expect(
      session.containerFiles['/opt/amnezia/awg/wg0.conf'],
      contains(serverPublicKey),
    );

    await tester.holdToConfirm(hold);
    await settle(tester);

    expect(find.text('No accesses issued'), findsOneWidget);
    expect(
      session.containerFiles['/opt/amnezia/awg/wg0.conf'],
      isNot(contains(serverPublicKey)),
    );
  });

  group('the condition an access is handed over under', () {
    /// The id is read back: a stored document carries none, so a fresh one is made.
    Future<void> writeRules(KeyBoundRules rules) async {
      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      await container
          .read(
            issuedRulesControllerProvider(server.id, 'amnezia-awg').notifier,
          )
          .save(rules);
    }

    Map<String, Object?> sharedContainer() {
      final payload = container.read(shareControllerProvider).value;
      final document = jsonDecode(
        utf8.decode(decodeVpnLink(payload!.text)!),
      ) as Map<String, Object?>;
      return (document['containers']! as List).single as Map<String, Object?>;
    }

    testWidgets('a rule is added from the create disc of its screen', (
      tester,
    ) async {
      await seed(amneziaServerJson(name: 'Чужой сервер'));
      await pumpApp(tester);
      await openShare(tester);
      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      container
          .read(routerProvider)
          .go(
            '${AppRoutes.shareKeyRules}?id=${server.id}&container=amnezia-awg',
          );
      await settle(tester);

      await tester.tap(find.byTooltip('Add a rule'));
      await settle(tester);

      expect(find.text('Add a rule'), findsOneWidget);
    });

    testWidgets('the name typed over for who set it hides with the names', (
      tester,
    ) async {
      await seed(amneziaServerJson());
      await pumpApp(tester);
      await writeRules(const KeyBoundRules(issuedBy: 'Office'));
      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      container
          .read(routerProvider)
          .go(
            '${AppRoutes.shareKeyRules}?id=${server.id}&container=amnezia-awg',
          );
      await settle(tester);
      expect(find.text('Office'), findsOneWidget);

      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: true);
      await privacy.setCategories({PrivacyCategory.names});
      await settle(tester);

      expect(find.text('Office'), findsNothing);
      expect(find.text('••••••'), findsOneWidget);
    });

    testWidgets('a removed rule comes back from its toast', (tester) async {
      await seed(amneziaServerJson(name: 'Чужой сервер'));
      await pumpApp(tester);
      await openShare(tester);
      const rules = KeyBoundRules(
        rules: [
          TrafficRule(
            kind: RuleKind.zone,
            value: 'ru',
            direction: RuleDirection.bypass,
          ),
        ],
      );
      await writeRules(rules);
      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      container
          .read(routerProvider)
          .go(
            '${AppRoutes.shareKeyRules}?id=${server.id}&container=amnezia-awg',
          );
      await settle(tester);

      await tester.tap(find.byIcon(AppIcons.delete).first);
      await settle(tester);
      final issued = issuedRulesControllerProvider(server.id, 'amnezia-awg');
      expect(container.read(issued).rules, isEmpty);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester);
      expect(container.read(issued).rules.single.value, 'ru');
    });

    testWidgets('rides inside the config that is handed over', (tester) async {
      await seed(amneziaServerJson(name: 'Чужой сервер'));
      await pumpApp(tester);
      await openShare(tester);
      await writeRules(
        const KeyBoundRules(
          issuedBy: 'Office',
          rules: [
            TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
      );
      await settle(tester);

      await tapButton(tester, 'Share');

      final rules = decodeKeyBoundRules(
        sharedContainer()[keyBoundRulesKey]! as Map<String, Object?>,
      );
      expect(rules.issuedBy, 'Office');
      expect(rules.rules.single.value, 'ru');
    });

    testWidgets('is signed with the server when nobody signed it', (
      tester,
    ) async {
      await seed(amneziaServerJson(name: 'Чужой сервер'));
      await pumpApp(tester);
      await openShare(tester);
      await writeRules(
        const KeyBoundRules(
          rules: [
            TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
      );
      await settle(tester);

      await tapButton(tester, 'Share');

      expect(
        decodeKeyBoundRules(
          sharedContainer()[keyBoundRulesKey]! as Map<String, Object?>,
        ).issuedBy,
        'Чужой сервер',
      );
    });

    testWidgets('the draft itself never leaves the machine', (tester) async {
      await seed(amneziaServerJson(name: 'Чужой сервер'));
      await pumpApp(tester);
      await openShare(tester);
      await writeRules(const KeyBoundRules(apps: ['com.example']));
      await settle(tester);

      await tapButton(tester, 'Share');

      expect(sharedContainer().containsKey(storedIssuedRulesKey), isFalse);
    });

    testWidgets('is on the config of an access handed over a second time', (
      tester,
    ) async {
      await seed(amneziaServerJson(name: 'Чужой сервер'));
      await pumpApp(tester);
      await openShare(tester);
      await writeRules(
        const KeyBoundRules(
          issuedBy: 'Office',
          rules: [
            TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
      );
      await settle(tester);

      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      await container
          .read(shareControllerProvider.notifier)
          .shareExisting(
            server: server,
            resent: [
              (
                container: server.containers.single,
                client: const ServerClient(clientId: 'peer-1', name: 'Phone'),
                isOwn: true,
              ),
            ],
            accessName: 'Phone',
          );
      await settle(tester);

      expect(
        decodeKeyBoundRules(
          sharedContainer()[keyBoundRulesKey]! as Map<String, Object?>,
        ).rules.single.value,
        'ru',
      );
    });

    testWidgets('a set published on the server marks the key', (tester) async {
      const source = ManagedRulesSource(address: '10.8.1.0', port: 8453);
      await seed(
        amneziaServerJson(name: 'Чужой сервер'),
        shaped: (server) => server.withContainer(
          server.containers.single.withPatch(
            ServerPatchId.managedRules,
            encodeManagedRulesSettings(source, const []),
          ),
        ),
      );
      await pumpApp(tester);
      await openShare(tester);

      await tapButton(tester, 'Share');

      expect(
        decodeManagedRulesSource(
          sharedContainer()[managedRulesKey]! as Map<String, Object?>,
        ),
        source,
      );
      expect(sharedContainer().containsKey(storedPatchesKey), isFalse);
    });

    testWidgets('a set AmneziaDNS publishes marks the key of any entrance', (
      tester,
    ) async {
      await seed(
        amneziaServerJson(name: 'Чужой сервер'),
        shaped: (server) {
          final installed = withAmneziaDnsService(server);
          final record = amneziaDnsRecordOf(installed);
          if (record == null) fail('AmneziaDNS has no record');
          return installed.withContainer(
            record.withPatch(
              ServerPatchId.managedRules,
              encodeManagedRulesSettings(amneziaDnsRulesSource, const []),
            ),
          );
        },
      );
      await pumpApp(tester);
      await openShare(tester);

      await tapButton(tester, 'Share');

      expect(
        decodeManagedRulesSource(
          sharedContainer()[managedRulesKey]! as Map<String, Object?>,
        ),
        amneziaDnsRulesSource,
      );
    });

    testWidgets('a config handed over with no condition carries none', (
      tester,
    ) async {
      await seed(amneziaServerJson(name: 'Чужой сервер'));
      await pumpApp(tester);
      await openShare(tester);

      await tapButton(tester, 'Share');

      expect(sharedContainer().containsKey(keyBoundRulesKey), isFalse);
    });
  });
}
