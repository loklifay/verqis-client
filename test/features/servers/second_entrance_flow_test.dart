import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/protocol_codec.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/setup/setup_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/ssh/fake_ssh_session.dart';
import '../../shared/widgets/hold.dart';
import 'machine_container.dart';

const String _first = 'amnezia-awg2';
const String _spare = 'verqis-awg-alt';
const String _key = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';

Map<String, Object?> _client(String address, int port) => <String, Object?>{
  ConfigKeys.config:
      '[Interface]\nAddress = $address/32\nPrivateKey = $_key\n\n'
      '[Peer]\nPublicKey = $_key\nAllowedIPs = 0.0.0.0/0\n'
      'Endpoint = 203.0.113.10:$port\n',
  ConfigKeys.hostName: '203.0.113.10',
  ConfigKeys.port: port,
  ConfigKeys.clientIp: address,
  ConfigKeys.clientPrivKey: _key,
  ConfigKeys.clientPubKey: _key,
  ConfigKeys.serverPubKey: _key,
  ConfigKeys.allowedIps: const ['0.0.0.0/0'],
  ConfigKeys.junkPacketCount: '4',
};

ContainerConfig _entrance(String name, String subnet, String port) {
  final client = _client('$subnet.2', int.parse(port));
  return ContainerConfig(
    containerName: name,
    protocolConfig: AwgProtocolConfig(
      server: <String, Object?>{
        ConfigKeys.port: port,
        ConfigKeys.transportProto: 'udp',
        ConfigKeys.subnetAddress: '$subnet.0',
        ConfigKeys.subnetCidr: '24',
      },
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
  );
}

Server _server({required bool withSpare, bool withCredentials = true}) =>
    Server(
      id: 'server-1',
      name: 'Test server',
      hostName: '203.0.113.10',
      containers: [
        _entrance(_first, '10.8.1', '55424'),
        if (withSpare) _entrance(_spare, '10.8.2', '55425'),
      ],
      defaultContainerName: _first,
      credentials: withCredentials
          ? const ServerCredentials(userName: 'root', secretData: 'secret')
          : null,
    );

void main() {
  late AppLocalizations l10n;
  late FakeSshSession session;
  late ProviderContainer container;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    session = FakeSshSession();
    container = await machineContainer(session);
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  /// The fake answers on the real event loop.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    await tester.pump();
  }

  Future<void> openCard(
    WidgetTester tester, {
    required bool withSpare,
    bool withCredentials = true,
  }) async {
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(_server(withSpare: withSpare, withCredentials: withCredentials));
    await pumpApp(tester);
    container.read(routerProvider).go('${AppRoutes.serverDetails}?id=server-1');
    await settle(tester);
  }

  group('offering a second entrance', () {
    testWidgets('a machine with one door is offered a spare', (tester) async {
      await openCard(tester, withSpare: false);

      expect(find.text(l10n.serverAddSecondEntrance), findsWidgets);
    });

    testWidgets('a machine with two is not offered a third', (tester) async {
      await openCard(tester, withSpare: true);

      expect(find.text(l10n.serverAddSecondEntrance), findsNothing);
    });

    testWidgets('a machine without SSH access is offered none', (tester) async {
      await openCard(tester, withSpare: false, withCredentials: false);

      expect(find.text(l10n.serverAddSecondEntrance), findsNothing);
    });
  });

  group('a card showing two entrances', () {
    testWidgets('names each of them by its role', (tester) async {
      await openCard(tester, withSpare: true);

      expect(
        find.text('${l10n.serverProtocolAwg} · ${l10n.serverEntrancePrimary}'),
        findsOneWidget,
      );
      expect(
        find.text('${l10n.serverProtocolAwg} · ${l10n.serverEntranceSpare}'),
        findsOneWidget,
      );
    });

    testWidgets('offers to remove either of them', (tester) async {
      await openCard(tester, withSpare: true);

      expect(
        find.widgetWithText(AppListTile, l10n.serverRemoveProtocol),
        findsNWidgets(2),
      );
    });
  });

  group('taking the spare off', () {
    testWidgets('leaves the first entrance where it was', (tester) async {
      await openCard(tester, withSpare: true);

      await tester.tap(
        find.widgetWithText(AppListTile, l10n.serverRemoveProtocol).last,
      );
      await settle(tester);
      await tester.holdToConfirm(
        find.widgetWithText(AppHoldButton, l10n.serverRemoveProtocol),
      );
      await settle(tester);

      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      expect(server.containers.map((entry) => entry.containerName), [_first]);
      expect(server.defaultContainerName, _first);
      expect(
        session.scripts.join('\n'),
        contains('docker rm -fv verqis-awg-alt'),
      );
    });
  });

  group('starting the second entrance', () {
    testWidgets('fills the wizard with a free port and subnet', (tester) async {
      await openCard(tester, withSpare: false);

      await tester.tap(find.text(l10n.serverAddSecondEntrance));
      await settle(tester);

      final draft = container.read(setupControllerProvider);
      expect(draft.container.wireName, _spare);
      expect(draft.existingServerId, 'server-1');
      expect(draft.serverParameters[ConfigKeys.port], '55425');
      expect(draft.serverParameters[ConfigKeys.subnetAddress], '10.8.2.0');
    });

    testWidgets('says the original client will not manage the machine', (
      tester,
    ) async {
      await openCard(tester, withSpare: false);

      await tester.tap(find.text(l10n.serverAddSecondEntrance));
      await settle(tester);

      expect(find.text(l10n.serverSecondEntranceWarning), findsOneWidget);
    });
  });
}
