import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/multihop_codec.dart';
import 'package:verqis_client/data/config/protocol_codec.dart';
import 'package:verqis_client/data/install/chain_stay.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/multihop_chain.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/features/servers/multihop_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/ssh/fake_ssh_session.dart';
import '../../shared/widgets/hold.dart';
import 'machine_container.dart';

const String _awg = 'amnezia-awg2';
const String _xray = 'amnezia-xray';
const String _serverKey = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';
const String _clientKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';

const String _serverConf =
    '''
[Interface]
PrivateKey = $_serverKey
Address = 10.8.1.1/24
ListenPort = 55424
Jc = 4
S4 = 12

[Peer]
PublicKey = $_clientKey
AllowedIPs = 10.8.1.2/32
''';

Map<String, Object?> _wireGuardClient() => <String, Object?>{
  ConfigKeys.config:
      '[Interface]\nAddress = 10.8.1.2/32\nPrivateKey = $_serverKey\n',
  ConfigKeys.hostName: '203.0.113.10',
  ConfigKeys.port: 55424,
  ConfigKeys.clientIp: '10.8.1.2',
  ConfigKeys.clientPrivKey: _serverKey,
  ConfigKeys.clientPubKey: _clientKey,
  ConfigKeys.serverPubKey: _serverKey,
  ConfigKeys.allowedIps: const ['0.0.0.0/0', '::/0'],
};

ContainerConfig _awgContainer({Map<String, Object?> patch = const {}}) {
  final client = _wireGuardClient();
  return ContainerConfig(
    containerName: _awg,
    protocolConfig: AwgProtocolConfig(
      server: const <String, Object?>{
        ConfigKeys.port: '55424',
        ConfigKeys.transportProto: 'udp',
        ConfigKeys.subnetAddress: '10.8.1.0',
        ConfigKeys.subnetCidr: '24',
      },
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
    patches: patch.isEmpty ? const {} : {ServerPatchId.multihop: patch},
  );
}

ContainerConfig _xrayContainer({MultihopExit? exit}) => ContainerConfig(
  containerName: _xray,
  protocolConfig: const XrayProtocolConfig(
    server: <String, Object?>{ConfigKeys.port: '443'},
    // As stored, so the server reads back the same once written down.
    client: <String, Object?>{
      ConfigKeys.config: '{"outbounds":[{"protocol":"vless"}]}',
      ConfigKeys.localPort: '10808',
    },
    protocolName: 'xray',
    clientConfig: XrayClientConfig(
      nativeConfig: '{"outbounds":[{"protocol":"vless"}]}',
      localPort: '10808',
    ),
  ),
  multihopExit: exit,
);

Server _server(
  String id,
  String name,
  String host,
  List<ContainerConfig> containers, {
  bool withCredentials = true,
}) => Server(
  id: id,
  name: name,
  hostName: host,
  containers: containers,
  defaultContainerName: containers.first.containerName,
  credentials: withCredentials
      ? const ServerCredentials(userName: 'root', secretData: 'secret')
      : null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;
  late ProviderContainer container;

  setUp(() async {
    session = FakeSshSession()
      ..containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          _serverConf
      ..containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'] =
          '$_serverKey\n'
      ..containerFiles['/opt/amnezia/awg/wireguard_psk.key'] = '$_clientKey\n'
      ..containerFiles['/opt/amnezia/start.sh'] =
          '#!/bin/bash\nawg-quick up awg0\ntail -f /dev/null\n'
      ..answer('command -v awg-quick', stdout: 'ready\n')
      ..answer('grep AllowedIPs', stdout: '');
    container = await machineContainer(session);
  });

  Future<void> add(List<Server> servers) async {
    await container.read(serversControllerProvider.future);
    for (final server in servers) {
      await container.read(serversControllerProvider.notifier).add(server);
    }
  }

  ContainerConfig? storedContainer(String serverId, String name) => container
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId)
      ?.tunnelContainerNamed(name);

  group('what a chain could leave through', () {
    test('one server offers nothing, and the screen says so', () async {
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer()]),
      ]);

      final view = await container.read(
        multihopControllerProvider('a', _awg).future,
      );

      expect(view.candidates, isEmpty);
      expect(view.isChained, isFalse);
    });

    test('a server without SSH is not a candidate', () async {
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer()]),
        _server('b', 'Imported', '198.51.100.7', [
          _awgContainer(),
        ], withCredentials: false),
      ]);

      final view = await container.read(
        multihopControllerProvider('a', _awg).future,
      );

      expect(view.candidates, isEmpty);
    });

    test('protocols are not mixed', () async {
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer()]),
        _server('b', 'Oslo', '198.51.100.7', [_xrayContainer()]),
      ]);

      final view = await container.read(
        multihopControllerProvider('a', _awg).future,
      );

      expect(view.candidates, isEmpty);
    });

    test('a second machine of the same family is one', () async {
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer()]),
        _server('b', 'Oslo', '198.51.100.7', [_awgContainer()]),
      ]);

      final view = await container.read(
        multihopControllerProvider('a', _awg).future,
      );

      expect(view.candidates, hasLength(1));
      expect(view.candidates.single.server.id, 'b');
    });

    test('the entry itself is never its own exit', () async {
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer()]),
      ]);
      final servers =
          container.read(serversControllerProvider).value?.servers ?? [];

      expect(
        exitCandidatesOf(servers, servers.single, _awgContainer()),
        isEmpty,
      );
    });
  });

  group('the WireGuard chain', () {
    Future<MultihopView> load() =>
        container.read(multihopControllerProvider('a', _awg).future);

    setUp(() async {
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer()]),
        _server('b', 'Oslo', '198.51.100.7', [_awgContainer()]),
      ]);
    });

    test('building it writes the link into the entry record', () async {
      final view = await load();
      final saved = await container
          .read(multihopControllerProvider('a', _awg).notifier)
          .enable(view.candidates.single, const ['10.8.1.2']);

      expect(saved, isA<Success<void>>());
      final link = decodeMultihop(
        storedContainer('a', _awg)?.settingsOfPatch(ServerPatchId.multihop) ??
            const {},
      );
      expect(link?.exitServerId, 'b');
      expect(link?.addresses, const ['10.8.1.2']);
      expect(link?.config, contains('Table = off'));
    });

    test('the exit is left holding one access, named for the entry', () async {
      final view = await load();
      await container
          .read(multihopControllerProvider('a', _awg).notifier)
          .enable(view.candidates.single, const ['10.8.1.2']);

      final table = session.containerFiles['/opt/amnezia/awg/clientsTable'];
      expect(table, contains('MultiHop: Berlin'));
      expect(table, contains(multihopEntryKey));
    });

    test('a subnet kept on the entry goes into the record packed', () async {
      final view = await load();
      final saved = await container
          .read(multihopControllerProvider('a', _awg).notifier)
          .enable(
            view.candidates.single,
            const ['10.8.1.2'],
            staySubnets: const ['192.0.2.0/24'],
          );

      expect(saved, isA<Success<void>>());
      final link = decodeMultihop(
        storedContainer('a', _awg)?.settingsOfPatch(ServerPatchId.multihop) ??
            const {},
      );
      expect(link?.stay.subnets, const ['192.0.2.0/24']);
      expect(unpackRanges(link?.stay.packedRanges ?? ''), const [
        '192.0.2.0/24',
      ]);
    });

    test('a country with no table at hand leaves both servers alone', () async {
      final view = await load();
      final uploads = session.containerUploads.length;
      final saved = await container
          .read(multihopControllerProvider('a', _awg).notifier)
          .enable(
            view.candidates.single,
            const ['10.8.1.2'],
            stayCountries: const ['kz'],
          );

      expect(
        saved,
        isA<Failure<void>>().having(
          (result) => result.failure.reason,
          'reason',
          GeoTablesFailureReason.setsMissing,
        ),
      );
      expect(session.containerUploads, hasLength(uploads));
      expect(
        storedContainer('a', _awg)?.hasPatch(ServerPatchId.multihop),
        isFalse,
      );
    });

    test('taking it down clears the entry record', () async {
      final view = await load();
      await container
          .read(multihopControllerProvider('a', _awg).notifier)
          .enable(view.candidates.single, const ['10.8.1.2']);

      final removal = await container
          .read(multihopControllerProvider('a', _awg).notifier)
          .disable();

      expect(removal, isA<Success<MultihopRemoval>>());
      expect(
        storedContainer('a', _awg)?.hasPatch(ServerPatchId.multihop),
        isFalse,
      );
    });
  });

  group('the XRay chain', () {
    setUp(() async {
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_xrayContainer()]),
        _server('b', 'Oslo', '198.51.100.7', [_xrayContainer()]),
      ]);
    });

    test('building it writes a pair of names and opens no session', () async {
      final view = await container.read(
        multihopControllerProvider('a', _xray).future,
      );
      await container
          .read(multihopControllerProvider('a', _xray).notifier)
          .enable(view.candidates.single, const []);

      expect(
        storedContainer('a', _xray)?.multihopExit,
        const MultihopExit(serverId: 'b', container: _xray),
      );
      expect(session.commands, isEmpty);
      expect(session.containerUploads, isEmpty);
    });

    test('taking it down takes the pair back off', () async {
      final view = await container.read(
        multihopControllerProvider('a', _xray).future,
      );
      await container
          .read(multihopControllerProvider('a', _xray).notifier)
          .enable(view.candidates.single, const []);

      await container
          .read(multihopControllerProvider('a', _xray).notifier)
          .disable();

      expect(storedContainer('a', _xray)?.multihopExit, isNull);
    });
  });

  group('the screen', () {
    Future<void> open(WidgetTester tester, String containerName) async {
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
          .go('${AppRoutes.multihop}?id=a&container=$containerName');
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
      }
      await tester.pump();
    }

    Future<void> rest(WidgetTester tester) async {
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
      }
      await tester.pump();
    }

    testWidgets('one server is told what a chain would need', (tester) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_xrayContainer()]),
      ]);

      await open(tester, _xray);

      expect(find.text(l10n.multihopNeedsSecondServer), findsOneWidget);
      expect(find.text(l10n.multihopEnable), findsNothing);
    });

    testWidgets('both halves say what they see, and the exit is offered', (
      tester,
    ) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_xrayContainer()]),
        _server('b', 'Oslo', '198.51.100.7', [_xrayContainer()]),
      ]);

      await open(tester, _xray);

      await tester.tap(find.text(l10n.multihopWhoSees));
      await rest(tester);
      expect(find.textContaining(l10n.multihopEntrySees), findsOneWidget);
      expect(find.textContaining(l10n.multihopExitSees), findsOneWidget);

      await tester.tap(find.text(l10n.multihopExitPick));
      await rest(tester);
      expect(find.text('Oslo'), findsOneWidget);
      expect(find.text(l10n.multihopEnable), findsOneWidget);
    });

    testWidgets('an exit named by its address hides with the addresses', (
      tester,
    ) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_xrayContainer()]),
        _server('b', '198.51.100.7', '198.51.100.7', [_xrayContainer()]),
      ]);
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: true);
      await privacy.setCategories({PrivacyCategory.addresses});

      await open(tester, _xray);
      expect(find.text('Berlin'), findsWidgets);

      await tester.tap(find.text(l10n.multihopExitPick));
      await rest(tester);
      expect(find.text('198.51.100.7'), findsNothing);

      await tester.tap(find.textContaining('•').last);
      await rest(tester);
      expect(find.text(l10n.multihopEnable), findsOneWidget);
      expect(find.text('198.51.100.7'), findsNothing);
    });

    testWidgets('a subnet typed on the screen is checked and shown', (
      tester,
    ) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer()]),
        _server('b', 'Oslo', '198.51.100.7', [_awgContainer()]),
      ]);
      await open(tester, _awg);

      Future<void> type(String text) async {
        await tester.tap(find.text(l10n.multihopStaySubnets));
        await rest(tester);
        await tester.enterText(find.byType(TextField).last, text);
        await tester.tap(find.text(l10n.commonApply).last);
        await rest(tester);
      }

      await type('2001:db8::/32');
      expect(
        find.text(l10n.protocolTunnelSubnetInvalid('2001:db8::/32')),
        findsOneWidget,
      );

      await type('192.0.2.7/24');
      expect(find.text('192.0.2.0/24'), findsOneWidget);
    });

    testWidgets('the accesses hide by their own names and addresses', (
      tester,
    ) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable([
        const ServerClient(clientId: _clientKey, name: 'Laptop'),
      ]);
      session.answer(
        'awg show',
        stdout: 'peer: $_clientKey\n  allowed ips: 10.8.1.2/32\n',
      );
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer()]),
        _server('b', 'Oslo', '198.51.100.7', [_awgContainer()]),
      ]);
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: true);
      await privacy.setCategories({PrivacyCategory.names});
      await open(tester, _awg);

      expect(find.text('Laptop · ${l10n.multihopThisDevice}'), findsOneWidget);
      expect(find.text('10.8.1.2'), findsOneWidget);

      await privacy.setCategories({
        PrivacyCategory.accessNames,
        PrivacyCategory.addresses,
      });
      await rest(tester);

      expect(find.text('•••••• · ${l10n.multihopThisDevice}'), findsOneWidget);
      expect(find.text('10.8.1.2'), findsNothing);
    });

    testWidgets('an XRay chain taken apart comes back when that is undone', (
      tester,
    ) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_xrayContainer()]),
        _server('b', 'Oslo', '198.51.100.7', [_xrayContainer()]),
      ]);
      await open(tester, _xray);

      await tester.tap(find.text(l10n.multihopExitPick));
      await rest(tester);
      await tester.tap(find.text('Oslo'));
      await rest(tester);
      await tester.tap(find.text(l10n.multihopEnable));
      await rest(tester);

      const chained = MultihopExit(serverId: 'b', container: _xray);
      expect(storedContainer('a', _xray)?.multihopExit, chained);

      await tester.tap(find.text(l10n.multihopDisable));
      await rest(tester);

      expect(storedContainer('a', _xray)?.multihopExit, isNull);

      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await rest(tester);

      expect(storedContainer('a', _xray)?.multihopExit, chained);
    });

    testWidgets('a chain built with its screen left is recorded and told', (
      tester,
    ) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer()]),
        _server('b', 'Oslo', '198.51.100.7', [_awgContainer()]),
      ]);
      await open(tester, _awg);
      await tester.tap(find.text(l10n.multihopExitPick));
      await rest(tester);
      await tester.tap(find.text('Oslo'));
      await rest(tester);
      final answered = Completer<void>();
      session.hold(RegExp('.'), answered.future);
      final enable = find.text(l10n.multihopEnable);
      await tester.ensureVisible(enable);
      await tester.tap(enable);
      await rest(tester);

      container.read(routerProvider).go(AppRoutes.servers);
      await rest(tester);
      answered.complete();
      await rest(tester);
      await rest(tester);

      expect(
        storedContainer('a', _awg)?.hasPatch(ServerPatchId.multihop),
        isTrue,
      );
      expect(find.text(l10n.multihopEnabled), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a chain that leaves IPv6 unmarked is laid again by Save', (
      tester,
    ) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      session.containerFiles[containerPathsOf(DockerContainer.awg2)
          .config] = _serverConf.replaceFirst(
        'AllowedIPs = 10.8.1.2/32',
        'AllowedIPs = 10.8.1.2/32, fd42:1:2::a08:102/128',
      );
      // As an older client laid it: IPv4 alone.
      session.answer(
        'ip link show hop0',
        stdout:
            'up\n-A PREROUTING -m comment '
            '--comment "verqis-multihop:$_awg:10.8.1.2:" -j MARK\n',
      );
      await add([
        _server('a', 'Berlin', '203.0.113.10', [
          _awgContainer(
            patch: encodeMultihop(
              const MultihopLink(
                exitServerId: 'b',
                exitContainer: _awg,
                exitClientId: _clientKey,
                address: '10.8.1.9',
                config: '[Interface]\nPrivateKey = $_serverKey\n',
                addresses: ['10.8.1.2'],
              ),
            ),
          ),
        ]),
        _server('b', 'Oslo', '198.51.100.7', [_awgContainer()]),
      ]);
      await open(tester, _awg);
      expect(find.textContaining(l10n.serverPatchStateAbsent), findsOneWidget);

      final save = find.widgetWithText(AppButton, l10n.commonSave);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await rest(tester);

      expect(
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.multihop,
        )],
        contains(
          'ip6tables -t mangle -A PREROUTING -i awg0 '
          '-s fd42:1:2::a08:102 ',
        ),
      );
      expect(
        decodeMultihop(
          storedContainer('a', _awg)!.settingsOfPatch(ServerPatchId.multihop),
        )?.addresses,
        ['10.8.1.2'],
      );
      await tester.pumpAndSettle();
    });

    testWidgets('a WireGuard chain is not taken apart by a short press', (
      tester,
    ) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      final link = encodeMultihop(
        const MultihopLink(
          exitServerId: 'b',
          exitContainer: _awg,
          exitClientId: _clientKey,
          address: '10.8.1.9',
          config: '[Interface]\nPrivateKey = $_serverKey\n',
          addresses: ['10.8.1.2'],
        ),
      );
      await add([
        _server('a', 'Berlin', '203.0.113.10', [_awgContainer(patch: link)]),
        _server('b', 'Oslo', '198.51.100.7', [_awgContainer()]),
      ]);
      await open(tester, _awg);

      final hold = find.widgetWithText(AppHoldButton, l10n.multihopDisable);
      await tester.ensureVisible(hold);
      await tester.holdToConfirm(
        hold,
        duration: const Duration(milliseconds: 200),
      );
      await rest(tester);

      expect(
        storedContainer('a', _awg)?.hasPatch(ServerPatchId.multihop),
        isTrue,
      );
      expect(find.text(l10n.multihopDisabled), findsNothing);
    });
  });
}
