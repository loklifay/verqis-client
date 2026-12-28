import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/setup/setup_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../servers/machine_container.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('XRay settings applied replace its entry in place, whole, and touch no '
      'other', () async {
    final session = FakeSshSession()
      ..containerFiles[xrayContainerPaths.uuid] =
          '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31\n'
      ..containerFiles[xrayContainerPaths.publicKey] = 'public\n'
      ..containerFiles[xrayContainerPaths.privateKey] = 'private\n'
      ..containerFiles[xrayContainerPaths.shortId] = 'a1b2c3d4e5f60718\n';
    final container = await machineContainer(session);
    final imported = decodeServer(id: 'a', json: amneziaServerJson());
    final neighbour = imported.containers.single.withPatch(ServerPatchId.bbr);
    final before = imported.copyWith(
      credentials: const ServerCredentials(
        userName: 'root',
        secretData: 'secret',
      ),
      containers: [
        ContainerConfig(
          containerName: DockerContainer.xray.wireName,
          protocolConfig: const XrayProtocolConfig(
            server: {ConfigKeys.port: '443'},
            client: {},
            protocolName: 'xray',
          ),
          patches: const {ServerPatchId.keyExpiry: {}},
          tunnelSubnets: const ['10.244.0.0/16'],
        ),
        neighbour,
      ],
    );
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(before);
    final defaults = await newContainerConfig(DockerContainer.xray);

    final result = await container
        .read(installControllerProvider.notifier)
        .reconfigure(before, DockerContainer.xray, {
          ...defaults.server,
          XraySettingKeys.site: 'www.example.org',
        });

    expect(result, isA<Success<void>>());
    final after = container
        .read(serversControllerProvider)
        .value!
        .servers
        .withId('a')!;
    expect(after.containers.map((entry) => entry.containerName), [
      DockerContainer.xray.wireName,
      neighbour.containerName,
    ]);
    expect(after.containers.last, same(neighbour));
    final xray = after.containers.first;
    expect(xray.protocolConfig.server[XraySettingKeys.site], 'www.example.org');
    expect(xray.protocolConfig.client, isNotEmpty);
    expect(xray.patches, isEmpty);
    expect(xray.tunnelSubnets, isEmpty);
    expect(after.defaultContainerName, before.defaultContainerName);
  });

  group('an expired password the server took', () {
    const old = ServerCredentials(userName: 'root', secretData: 'old');
    const another = Server(
      id: 'b',
      name: 'Oslo',
      hostName: '198.51.100.7',
      containers: [],
      credentials: ServerCredentials(userName: 'root', secretData: 'other'),
    );

    late ProviderContainer container;
    late Completer<void> taken;

    setUp(() async {
      taken = Completer<void>();
      container = await machineContainer(
        FakeSshSession(),
        overrides: [
          sshChangePasswordProvider.overrideWithValue(
            ({
              required hostName,
              required credentials,
              required newPassword,
              currentPassword,
              checkHostKey,
            }) => taken.future,
          ),
        ],
      );
      await container.read(serversControllerProvider.future);
      final servers = container.read(serversControllerProvider.notifier);
      await servers.add(
        const Server(
          id: 'a',
          name: 'Berlin',
          hostName: '203.0.113.10',
          containers: [],
          credentials: old,
        ),
      );
      await servers.add(another);
    });

    Server stored(String id) =>
        container.read(serversControllerProvider).value!.servers.withId(id)!;

    test('is stored though the wizard was left meanwhile', () async {
      final screen = container.listen(setupControllerProvider, (_, _) {});
      final wizard = container.read(setupControllerProvider.notifier)
        ..startForServer(stored('a'));

      final changing = wizard.changeExpiredPassword('fresh', null);
      await pumpEventQueue();
      screen.close();
      await pumpEventQueue();
      taken.complete();

      expect(await changing, isA<Success<ServerCredentials>>());
      expect(stored('a').credentials?.secretData, 'fresh');
    });

    test('stays out of a wizard started anew on another machine', () async {
      container.listen(setupControllerProvider, (_, _) {});
      final wizard = container.read(setupControllerProvider.notifier)
        ..startForServer(stored('a'));

      final changing = wizard.changeExpiredPassword('fresh', null);
      await pumpEventQueue();
      wizard.startForServer(another);
      taken.complete();
      await changing;

      expect(stored('a').credentials?.secretData, 'fresh');
      expect(container.read(setupControllerProvider).secret, 'other');
      expect(stored('b').credentials, another.credentials);
    });
  });
}
