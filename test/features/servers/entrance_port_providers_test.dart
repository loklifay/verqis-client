import 'dart:async';

import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/server_mover.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/entrance_port_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/install/recording_install_foreground.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import 'machine_container.dart';

void main() {
  test('a port moves with its screen left before the notice stood', () async {
    final answering = Completer<void>();
    final foreground = RecordingInstallForeground()
      ..answering = answering.future;
    final session = FakeSshSession();
    final container = await machineContainer(
      session,
      overrides: [installForegroundProvider.overrideWithValue(foreground)],
    );
    const server = Server(
      id: 'a',
      name: 'Berlin',
      hostName: '203.0.113.10',
      containers: [
        ContainerConfig(
          containerName: 'amnezia-awg2',
          protocolConfig: AwgProtocolConfig(
            server: {'port': '55424'},
            client: {},
          ),
        ),
      ],
      defaultContainerName: 'amnezia-awg2',
      credentials: ServerCredentials(userName: 'root', secretData: 'secret'),
    );
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(server);
    final stages = <MigrationStage>[];

    final moving = container
        .read(entrancePortControllerProvider.notifier)
        .run(
          server,
          'amnezia-awg2',
          2000,
          title: 'Moving',
          stageText: (stage) {
            stages.add(stage);
            return stage.name;
          },
          failureText: (failure) => '$failure',
        );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    answering.complete();
    await moving;

    expect(stages.length, greaterThan(1), reason: 'the mover was started');
    expect(foreground.held, isFalse);
  });

  test('a port moves with the tunnel it would cut taken down', () async {
    final channel = FakeTunnelChannel();
    final stopsAtLogin = <int>[];
    final session = FakeSshSession();
    final container = await machineContainer(
      session,
      channel: channel,
      connect: ({required hostName, required credentials, checkHostKey}) async {
        stopsAtLogin.add(channel.stopCalls);
        return session;
      },
    );
    final server =
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'Berlin'),
        ).copyWith(
          credentials: const ServerCredentials(
            userName: 'root',
            secretData: 'secret',
          ),
        );
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(server);
    container.read(connectionStateControllerProvider);
    channel.emitStatus(ConnectionStatus.connected);
    await Future<void>.delayed(Duration.zero);

    final moving = container
        .read(entrancePortControllerProvider.notifier)
        .run(
          server,
          server.defaultContainer!.containerName,
          2000,
          title: 'Moving',
          stageText: (stage) => stage.name,
          failureText: (failure) => '$failure',
        );
    while (channel.stopCalls == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    channel.emitStatus(ConnectionStatus.disconnected);
    await moving;

    expect(stopsAtLogin, everyElement(1));
    expect(channel.startedWith, hasLength(1));
  });
}
