import 'dart:async';

import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/server_mover.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/migrate_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/install/recording_install_foreground.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import 'machine_container.dart';

/// `od -An -v -tx1` as the machine writes it: enough bytes to be an archive.
const String _dump = ' 1f 8b 00 ff 41 42 43\n';

Server _server() => const Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [
    ContainerConfig(
      containerName: 'amnezia-awg2',
      protocolConfig: AwgProtocolConfig(server: {}, client: {}),
    ),
  ],
  defaultContainerName: 'amnezia-awg2',
  credentials: ServerCredentials(userName: 'root', secretData: 'old'),
);

void main() {
  late FakeSshSession session;
  late Completer<void> installing;
  late Completer<void> installed;
  late ProviderContainer container;
  late RecordingInstallForeground foreground;
  late FakeTunnelChannel channel;

  /// How often the tunnel had been stopped at each login.
  late List<int> stopsAtLogin;

  setUp(() async {
    session = FakeSshSession()..answer('od -An -v -tx1', stdout: _dump);
    foreground = RecordingInstallForeground();
    channel = FakeTunnelChannel();
    stopsAtLogin = [];
    installing = Completer<void>();
    installed = Completer<void>();
    container = await machineContainer(
      session,
      channel: channel,
      connect: ({required hostName, required credentials, checkHostKey}) async {
        stopsAtLogin.add(channel.stopCalls);
        return session;
      },
      overrides: [
        installForegroundProvider.overrideWithValue(foreground),
        serverMoverProvider.overrideWithValue(
          ({required openSource, required openTarget}) => ServerMover(
            openSource: openSource,
            openTarget: openTarget,
            clearContainer: (session, container, {required hostName}) async {},
            installContainer:
                (
                  session,
                  container,
                  config, {
                  required hostName,
                  required credentials,
                  required inPlace,
                }) async* {
                  installing.complete();
                  await installed.future;
                },
            installService: (session, server, service, config) =>
                const Stream<InstallProgress>.empty(),
          ),
        ),
      ],
    );
  });

  test('an edit made while the move runs outlives its record', () async {
    final servers = container.read(serversControllerProvider.notifier);
    await container.read(serversControllerProvider.future);
    await servers.add(_server());

    final moving = container
        .read(migrateControllerProvider.notifier)
        .run(
          _server(),
          (
            hostName: '198.51.100.7',
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: 'new',
            ),
            passphrases: (server: null, jumpHost: null),
            sameMachine: false,
            retireSource: false,
          ),
          title: 'Moving',
          stageText: (stage) => stage.name,
          failureText: (failure) => '$failure',
        );
    await installing.future;
    await servers.edit('a', (stored) => stored.copyWith(name: 'Hamburg'));
    installed.complete();
    await moving;

    expect(
      container.read(migrateControllerProvider),
      isA<MigrationSucceeded>(),
    );
    final stored = container
        .read(serversControllerProvider)
        .value!
        .servers
        .withId('a')!;
    expect(stored.name, 'Hamburg');
    expect(stored.hostName, '198.51.100.7');
    expect(stored.credentials?.secretData, 'new');
  });

  test(
    'a rebuild takes down the tunnel it would cut, and raises it again',
    () async {
      final server = decodeServer(
        id: 'a',
        json: amneziaServerJson(name: 'Berlin'),
      ).copyWith(credentials: _server().credentials);
      await container.read(serversControllerProvider.future);
      await container.read(serversControllerProvider.notifier).add(server);
      container.read(connectionStateControllerProvider);
      channel.emitStatus(ConnectionStatus.connected);
      await Future<void>.delayed(Duration.zero);
      installed.complete();

      final rebuilding = container
          .read(migrateControllerProvider.notifier)
          .run(
            server,
            (
              hostName: server.hostName,
              credentials: server.credentials!,
              passphrases: (server: null, jumpHost: null),
              sameMachine: true,
              retireSource: false,
            ),
            title: 'Moving',
            stageText: (stage) => stage.name,
            failureText: (failure) => '$failure',
          );
      while (channel.stopCalls == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      channel.emitStatus(ConnectionStatus.disconnected);
      await rebuilding;

      expect(stopsAtLogin, everyElement(1));
      expect(channel.startedWith, hasLength(1));
    },
  );

  test('a move begins with its screen already left', () async {
    final servers = container.read(serversControllerProvider.notifier);
    await container.read(serversControllerProvider.future);
    await servers.add(_server());
    final answering = Completer<void>();
    foreground.answering = answering.future;
    installed.complete();

    final moving = container
        .read(migrateControllerProvider.notifier)
        .run(
          _server(),
          (
            hostName: '198.51.100.7',
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: 'new',
            ),
            passphrases: (server: null, jumpHost: null),
            sameMachine: false,
            retireSource: false,
          ),
          title: 'Moving',
          stageText: (stage) => stage.name,
          failureText: (failure) => '$failure',
        );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    answering.complete();
    await moving;

    expect(
      container
          .read(serversControllerProvider)
          .value
          ?.servers
          .withId('a')
          ?.hostName,
      '198.51.100.7',
    );
  });
}
