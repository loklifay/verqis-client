import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/awg_conf.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/obfuscation_handover_codec.dart';
import 'package:verqis_client/data/config/protocol_codec.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/obfuscation_rotation.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/patches/tunnel_responder_patch.dart';
import 'package:verqis_client/data/share/issued_configs.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/obfuscation_providers.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/share/share_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

const String _containerName = 'amnezia-awg2';
const String _ownKey = 'aFbCd3EfGh4IjKlMnOpQrStUvWxYz012345678abcd=';
const String _otherKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _serverKey = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';

const String _serverConf =
    '''
[Interface]
PrivateKey = $_serverKey
Address = 10.8.1.1/24
ListenPort = 55424
Jc = 4
Jmin = 40
Jmax = 70
S1 = 30
S2 = 47
S3 = 20
S4 = 12
H1 = 1
H2 = 2
H3 = 3
H4 = 4

[Peer]
PublicKey = $_ownKey
AllowedIPs = 10.8.1.2/32

[Peer]
PublicKey = $_otherKey
AllowedIPs = 10.8.1.3/32
''';

const String _clientConf =
    '''
[Interface]
Address = 10.8.1.2/32
DNS = 1.1.1.1, 1.0.0.1
PrivateKey = $_serverKey
Jc = 4
Jmin = 40
Jmax = 70
S1 = 30
H1 = 1

[Peer]
PublicKey = $_serverKey
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = 203.0.113.10:55424
PersistentKeepalive = 25-35
''';

String get _confPath => containerPathsOf(DockerContainer.awg2).config;

Map<String, Object?> _client() => <String, Object?>{
  ConfigKeys.config: _clientConf,
  ConfigKeys.hostName: '203.0.113.10',
  ConfigKeys.port: 55424,
  ConfigKeys.clientIp: '10.8.1.2',
  ConfigKeys.clientPrivKey: _serverKey,
  ConfigKeys.clientPubKey: _ownKey,
  ConfigKeys.serverPubKey: _serverKey,
  ConfigKeys.allowedIps: const ['0.0.0.0/0', '::/0'],
  ConfigKeys.junkPacketCount: '4',
  ConfigKeys.junkPacketMinSize: '40',
  ConfigKeys.junkPacketMaxSize: '70',
  ConfigKeys.initPacketJunkSize: '30',
  ConfigKeys.initPacketMagicHeader: '1',
};

/// What the container's responder answers ahead of the switch.
final String _preparedDocument = preparedObfuscationDocument(const {
  ConfigKeys.junkPacketCount: '9',
  ConfigKeys.junkPacketMinSize: '16',
  ConfigKeys.junkPacketMaxSize: '64',
});

String get _preparedPath => TunnelResponderPatch.preparedPath(_containerName);

Server _server({bool withCredentials = true, bool withResponder = false}) {
  final client = _client();
  return Server(
    id: 'server-1',
    name: 'Test server',
    hostName: '203.0.113.10',
    containers: [
      ContainerConfig(
        containerName: _containerName,
        protocolConfig: AwgProtocolConfig(
          server: const <String, Object?>{
            ConfigKeys.port: '55424',
            ConfigKeys.transportProto: 'udp',
            ConfigKeys.subnetAddress: '10.8.1.0',
            ConfigKeys.subnetCidr: '24',
            ConfigKeys.junkPacketCount: '4',
          },
          client: client,
          clientConfig: decodeWireGuardClient(client),
        ),
        patches: {
          if (withResponder)
            ServerPatchId.tunnelResponder: TunnelResponderPatch.request(
              prepared: _preparedDocument,
            ),
        },
      ),
    ],
    defaultContainerName: _containerName,
    credentials: withCredentials
        ? const ServerCredentials(userName: 'root', secretData: 'secret')
        : null,
  );
}

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late InMemorySecureStore stale;
  late FakeSshSession session;
  late ProviderContainer container;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    stale = InMemorySecureStore();
    session = FakeSshSession()
      ..containerFiles[_confPath] = _serverConf
      ..containerFiles[PatchEntrypoint.script] = '#!/bin/bash\nexec stock\n';

    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store, staleAccesses: stale).overrides,
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(
          ({
            required String hostName,
            required credentials,
            checkHostKey,
          }) async => session,
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  /// The fake and the key generation answer on the real event loop.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    await tester.pump();
  }

  Future<void> addServer({
    bool withCredentials = true,
    bool withResponder = false,
  }) async {
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(
          _server(
            withCredentials: withCredentials,
            withResponder: withResponder,
          ),
        );
  }

  ContainerConfig stored() => container
      .read(serversControllerProvider)
      .value!
      .servers
      .first
      .containers
      .first;

  Future<void> openObfuscation(WidgetTester tester) async {
    container.read(routerProvider).go('${AppRoutes.obfuscation}?id=server-1');
    await settle(tester);
  }

  Future<void> tapButton(WidgetTester tester, String label) async {
    final button = find.widgetWithText(AppButton, label);
    await tester.ensureVisible(button.first);
    await tester.pumpAndSettle();
    await tester.tap(button.first);
    await settle(tester);
  }

  Future<void> hold(WidgetTester tester, String label) async {
    final button = find.widgetWithText(AppHoldButton, label);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.holdToConfirm(button);
    await settle(tester);
  }

  Future<void> tapRow(WidgetTester tester, String title) async {
    final row = find.widgetWithText(AppListTile, title);
    await tester.ensureVisible(row.first);
    await tester.pumpAndSettle();
    await tester.tap(row.first);
    await settle(tester);
  }

  testWidgets('a server without access says what is missing is the access', (
    tester,
  ) async {
    await addServer(withCredentials: false);
    await pumpApp(tester);
    await openObfuscation(tester);

    expect(find.text(l10n.obfuscationNeedsAccess), findsOneWidget);
  });

  testWidgets('the set shown is the one the container is running', (
    tester,
  ) async {
    // The file on the server is the source of truth, not the stored config.
    await addServer();
    await pumpApp(tester);
    await openObfuscation(tester);

    expect(find.text(l10n.obfuscationCurrent), findsOneWidget);
    expect(find.text('47'), findsOneWidget, reason: 'S2 off the container');
    expect(find.text(l10n.obfuscationAffectedCount(1)), findsOneWidget);
  });

  testWidgets('a set that cannot be read is said so, and read again on '
      'asking', (tester) async {
    final working = session;
    session = FakeSshSession()
      ..failWith(_confPath, const ConfigFailure(ConfigFailureReason.missing));
    await addServer();
    await pumpApp(tester);
    await openObfuscation(tester);

    expect(find.text(l10n.obfuscationFailedTitle), findsOneWidget);

    session = working;
    await tapButton(tester, l10n.commonRetry);

    expect(find.text(l10n.obfuscationFailedTitle), findsNothing);
    expect(find.text(l10n.obfuscationCurrent), findsOneWidget);
  });

  testWidgets('a rolled-over set reaches the container and this device', (
    tester,
  ) async {
    await addServer();
    await pumpApp(tester);
    await openObfuscation(tester);

    await tapRow(tester, l10n.obfuscationGenerate);
    expect(find.text(l10n.screenAwgGenerator), findsWidgets);
    await tapButton(tester, l10n.awgGeneratorUse);

    expect(find.text(l10n.obfuscationProposed), findsOneWidget);
    expect(
      find.text(l10n.obfuscationApplyConsequence),
      findsOneWidget,
      reason: 'the price stands under the hold that pays it',
    );
    await hold(tester, l10n.obfuscationApplyNow);

    final written = readAwgObfuscation(session.containerFiles[_confPath]!);
    expect(written[ConfigKeys.headerProtectionKey], isNotNull);
    expect(written[ConfigKeys.junkPacketMinSize], '10');
    expect(written[ConfigKeys.junkPacketMaxSize], '50');

    final stored = container
        .read(serversControllerProvider)
        .value!
        .servers
        .first
        .containers
        .first;
    expect(
      stored.protocolConfig.client[ConfigKeys.junkPacketMinSize],
      '10',
      reason: 'the config this device connects with went with it',
    );
    expect(
      stored.protocolConfig.client[ConfigKeys.config],
      contains('Jc = ${written[ConfigKeys.junkPacketCount]}'),
    );

    final waiting = container.read(staleAccessesControllerProvider).value!;
    expect(
      waiting.holds(
        const IssuedAccess(
          serverId: 'server-1',
          containerName: _containerName,
          clientId: _otherKey,
        ),
      ),
      isTrue,
    );
    expect(
      waiting.holds(
        const IssuedAccess(
          serverId: 'server-1',
          containerName: _containerName,
          clientId: _ownKey,
        ),
      ),
      isFalse,
      reason: 'this device updated itself',
    );
  });

  testWidgets('going back puts the set that was working on the server', (
    tester,
  ) async {
    await addServer();
    await pumpApp(tester);
    await openObfuscation(tester);

    await tapRow(tester, l10n.obfuscationGenerate);
    await tapButton(tester, l10n.awgGeneratorUse);
    await hold(tester, l10n.obfuscationApplyNow);

    expect(
      find.widgetWithText(AppHoldButton, l10n.obfuscationRollBack),
      findsNothing,
      reason: 'the row unfolds the hold rather than acting',
    );
    await tapRow(tester, l10n.obfuscationRollBack);
    await hold(tester, l10n.obfuscationRollBack);

    final written = readAwgObfuscation(session.containerFiles[_confPath]!);
    expect(written[ConfigKeys.junkPacketCount], '4');
    expect(written[ConfigKeys.responsePacketJunkSize], '47');
    expect(written.containsKey(ConfigKeys.headerProtectionKey), isFalse);
    expect(
      await readPreviousObfuscation(
        session: session,
        container: DockerContainer.awg2,
      ),
      isNull,
      reason: 'one step back and no further',
    );
    expect(find.text(l10n.obfuscationRollBack), findsNothing);
  });

  testWidgets('a rotation takes the tunnel of this server down first', (
    tester,
  ) async {
    await addServer();
    await pumpApp(tester);
    container.read(connectionStateControllerProvider);
    channel.emitStatus(ConnectionStatus.connected);
    await settle(tester);

    // Without a listener the controller disposes itself mid-read.
    final watching = container.listen(
      obfuscationControllerProvider('server-1', _containerName),
      (previous, next) {},
    );
    addTearDown(watching.close);
    final controller = container.read(
      obfuscationControllerProvider('server-1', _containerName).notifier,
    );
    await container.read(
      obfuscationControllerProvider('server-1', _containerName).future,
    );

    final rotation = controller.apply(const <String, Object?>{
      ConfigKeys.junkPacketCount: '9',
      ConfigKeys.junkPacketMinSize: '16',
      ConfigKeys.junkPacketMaxSize: '64',
    });
    await settle(tester);
    channel.emitStatus(ConnectionStatus.disconnected);
    await settle(tester);
    await rotation;

    expect(channel.stopCalls, greaterThan(0), reason: 'taken down');
    expect(channel.startedWith, hasLength(1), reason: 'and raised again');
    expect(
      readAwgObfuscation(session.containerFiles[_confPath]!),
      containsPair(ConfigKeys.junkPacketCount, '9'),
    );
  });

  testWidgets('a rotation whose stop was refused leaves the server and the '
      'tunnel as they were', (tester) async {
    await addServer();
    await pumpApp(tester);
    container.read(connectionStateControllerProvider);
    channel.emitStatus(ConnectionStatus.connected);
    await settle(tester);

    final watching = container.listen(
      obfuscationControllerProvider('server-1', _containerName),
      (previous, next) {},
    );
    addTearDown(watching.close);
    final controller = container.read(
      obfuscationControllerProvider('server-1', _containerName).notifier,
    );
    await container.read(
      obfuscationControllerProvider('server-1', _containerName).future,
    );
    channel.stopFailure = const PlatformFailure(
      PlatformFailureReason.callFailed,
    );

    final rotation = controller.apply(const <String, Object?>{
      ConfigKeys.junkPacketCount: '9',
      ConfigKeys.junkPacketMinSize: '16',
      ConfigKeys.junkPacketMaxSize: '64',
    });
    for (var turn = 0; turn < 8; turn++) {
      await tester.pump(const Duration(seconds: 1));
    }

    expect(await rotation, isA<Failure<void>>());
    expect(channel.startedWith, isEmpty);
    expect(
      readAwgObfuscation(session.containerFiles[_confPath]!),
      containsPair(ConfigKeys.junkPacketCount, '4'),
    );
    channel.stopFailure = null;
    channel.emitStatus(ConnectionStatus.disconnected);
    await settle(tester);
  });

  testWidgets('a prepared set reaches the responder and not the interface', (
    tester,
  ) async {
    await addServer();
    await pumpApp(tester);
    await openObfuscation(tester);

    await tapRow(tester, l10n.obfuscationGenerate);
    await tapButton(tester, l10n.awgGeneratorUse);
    await tapButton(tester, l10n.obfuscationPrepare);

    final prepared = TunnelResponderPatch.preparedOf(
      stored().settingsOfPatch(ServerPatchId.tunnelResponder),
    );
    expect(
      parsePreparedObfuscation(prepared ?? '')?[ConfigKeys.junkPacketMinSize],
      '10',
      reason: 'the generated set, as the engine takes it',
    );
    expect(
      readAwgObfuscation(session.containerFiles[_confPath]!),
      containsPair(ConfigKeys.junkPacketCount, '4'),
      reason: 'the interface keeps its set until it is applied',
    );
    expect(channel.stopCalls, 0);
  });

  testWidgets('applying the prepared set spares the accesses that fetched it', (
    tester,
  ) async {
    session
      ..containerFiles[_preparedPath] = _preparedDocument
      ..containerFiles[TunnelResponderPatch.takenPath(_containerName)] =
          '0301080A\n'
      ..answer(
        'show all',
        stdout: 'peer: $_otherKey\n  allowed ips: 10.8.1.3/32\n',
      );
    await addServer(withResponder: true);
    await pumpApp(tester);
    await openObfuscation(tester);

    expect(find.text(l10n.obfuscationPrepared), findsOneWidget);
    expect(
      find.textContaining(l10n.obfuscationPreparedTaken(1, 1)),
      findsOneWidget,
      reason: 'on the status line of what the server runs',
    );

    await hold(tester, l10n.obfuscationApply);

    expect(
      readAwgObfuscation(session.containerFiles[_confPath]!),
      containsPair(ConfigKeys.junkPacketCount, '9'),
    );
    expect(
      stored().protocolConfig.client[ConfigKeys.junkPacketCount],
      '9',
      reason: 'this device went with the server',
    );
    expect(
      TunnelResponderPatch.preparedOf(
        stored().settingsOfPatch(ServerPatchId.tunnelResponder),
      ),
      isNull,
      reason: 'an applied set is not prepared any more',
    );
    expect(
      container
          .read(staleAccessesControllerProvider)
          .value!
          .holds(
            const IssuedAccess(
              serverId: 'server-1',
              containerName: _containerName,
              clientId: _otherKey,
            ),
          ),
      isFalse,
      reason: 'its tunnel address fetched the set',
    );
  });

  testWidgets('withdrawing leaves nothing prepared', (tester) async {
    session.containerFiles[_preparedPath] = _preparedDocument;
    await addServer(withResponder: true);
    await pumpApp(tester);
    await openObfuscation(tester);

    session.containerFiles.remove(_preparedPath);
    await tapButton(tester, l10n.obfuscationWithdraw);

    expect(
      TunnelResponderPatch.preparedOf(
        stored().settingsOfPatch(ServerPatchId.tunnelResponder),
      ),
      isNull,
    );
    expect(find.text(l10n.obfuscationPrepared), findsNothing);
  });
}
