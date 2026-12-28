import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/connection_endpoint.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/patches/key_expiry_patch.dart';
import 'package:verqis_client/data/share/issued_configs.dart';
import 'package:verqis_client/data/share/share_export.dart';
import 'package:verqis_client/data/ssh/access_key.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/access_limit.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/share/share_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../servers/machine_container.dart';

const String _uuid = '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;
  late ProviderContainer container;
  late Completer<void> answered;

  setUp(() async {
    session = FakeSshSession();
    answered = Completer<void>()..complete();
    container = await machineContainer(
      session,
      connect: ({required hostName, required credentials, checkHostKey}) async {
        await answered.future;
        return session;
      },
    );
    await container.read(serversControllerProvider.future);
  });

  Future<Server> added(Map<String, Object?> json) async {
    final server = decodeServer(
      id: 'a',
      json: json
        ..['userName'] = 'root'
        ..['password'] = 'secret',
    );
    await container.read(serversControllerProvider.notifier).add(server);
    return server;
  }

  /// The screen goes while the server has not answered yet.
  Future<T> leaving<T>(
    Future<T> Function(ShareController controller) work,
  ) async {
    answered = Completer<void>();
    final screen = container.listen(shareControllerProvider, (_, _) {});
    final working = work(container.read(shareControllerProvider.notifier));
    await pumpEventQueue();
    screen.close();
    await pumpEventQueue();
    answered.complete();
    return working;
  }

  group('the client halves this device keeps', () {
    late InMemorySecureStore issued;
    late Server server;
    late ContainerConfig entrance;

    setUp(() async {
      issued = InMemorySecureStore();
      container = await machineContainer(
        session,
        stores: TestStores(issuedConfigs: issued),
      );
      server = decodeServer(id: 'a', json: amneziaServerJson());
      entrance = server.containers.single;
    });

    IssuedAccess access(String clientId) => IssuedAccess(
      serverId: 'a',
      containerName: entrance.containerName,
      clientId: clientId,
    );

    IssuedConfigsController controller() =>
        container.read(issuedConfigsControllerProvider.notifier);

    Future<IssuedConfigs> held() =>
        container.read(issuedConfigsControllerProvider.future);

    Future<IssuedConfigs> stored() async =>
        switch (await IssuedConfigsRepository(issued).load()) {
          Success(:final value) => value,
          Failure(:final failure) => fail('unreadable: $failure'),
        };

    Future<void> issuedByConsole() =>
        IssuedConfigsRepository(issued)
            .update((configs) => configs.added(access('console'), entrance));

    test('join the ones the console issued under an open window', () async {
      await held();
      await issuedByConsole();

      await controller().remember(access('window'), entrance);
      expect(
        await controller().replace(access('window'), entrance),
        isA<Success<void>>(),
      );

      final configs = await stored();
      expect(configs.holds(access('window')), isTrue);
      expect(configs.holds(access('console')), isTrue);
    });

    test('move to the new address, the console\'s among them', () async {
      await controller().remember(access('window'), entrance);
      await issuedByConsole();

      final moved = await controller().moveHost(
        server,
        from: server.hostName,
        to: 'new.example.org',
      );

      expect(
        {for (final access in moved) access.clientId},
        {'window', 'console'},
      );
      final configs = await stored();
      for (final id in ['window', 'console']) {
        final config = configs[access(id)];
        expect(config, isNotNull, reason: id);
        expect(
          withIssuedHost(config!, from: server.hostName, to: 'x'),
          same(config),
          reason: '$id still names the old address',
        );
      }
    });

    test('never take the place of a document that cannot be read', () async {
      await issuedByConsole();
      issued.loadFailure = const StorageFailure(
        StorageFailureReason.keychainUnavailable,
      );
      issued.saves = 0;

      await controller().remember(access('first'), entrance);
      expect(
        await controller().replace(access('refused'), entrance),
        isA<Failure<void>>(),
      );

      expect(issued.saves, 0);
      expect((await held()).holds(access('first')), isTrue);
      expect((await held()).holds(access('refused')), isFalse);

      issued.loadFailure = null;
      await controller().remember(access('second'), entrance);

      final configs = await stored();
      for (final id in ['console', 'first', 'second']) {
        expect(configs.holds(access(id)), isTrue, reason: id);
      }
      expect(configs.holds(access('refused')), isFalse);
    });

    test('a change the file refused does not outlive a reread', () async {
      await held();
      issued.loadFailure = const StorageFailure(
        StorageFailureReason.keychainUnavailable,
      );
      await controller().remember(access('refused'), entrance);

      issued.loadFailure = null;
      container.invalidate(issuedConfigsControllerProvider);
      await held();
      await controller().remember(access('next'), entrance);

      final configs = await stored();
      expect(configs.holds(access('next')), isTrue);
      expect(configs.holds(access('refused')), isFalse);
    });
  });

  group('a share whose screen is left', () {
    test('still keeps the file and the deadline of what it issued', () async {
      final paths = containerPathsOf(DockerContainer.awg);
      session
        ..containerFiles[paths.config] = '[Interface]\nListenPort = 55424\n'
        ..containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'] =
            serverPublicKey
        ..containerFiles['/opt/amnezia/awg/wireguard_psk.key'] = presharedKey
        ..containerFiles['/opt/amnezia/start.sh'] = '#!/bin/bash\n'
        ..answer('command -v systemctl', stdout: '/usr/bin/systemctl');
      final server = await added(amneziaServerJson());
      final entrance = server.containers.single;

      await leaving(
        (controller) => controller.share(
          ShareRequest(
            server: server,
            containers: [entrance],
            format: ShareFormat.amnezia,
            clientName: 'Laptop',
            expiresAt: DateTime.now().add(const Duration(days: 7)),
          ),
        ),
      );

      final issued = parseClientsTable(
        session.containerFiles[clientsTablePath(DockerContainer.awg)] ?? '',
      ).single;
      final kept = await container.read(issuedConfigsControllerProvider.future);
      expect(
        kept.holds(
          IssuedAccess(
            serverId: 'a',
            containerName: entrance.containerName,
            clientId: issued.clientId,
          ),
        ),
        isTrue,
      );
      final stored = container
          .read(serversControllerProvider)
          .value!
          .servers
          .withId('a')!;
      expect(
        decodeKeyExpiryDeadlines(
          stored.containers.single.settingsOfPatch(ServerPatchId.keyExpiry),
        ).keys,
        [issued.clientId],
      );
    });

    group('handing an access over again', () {
      late Server server;
      late IssuedAccess access;

      setUp(() async {
        session
          ..containerFiles[xrayContainerPaths.publicKey] = 'public\n'
          ..containerFiles[xrayContainerPaths.shortId] = 'a1b2c3d4e5f60718\n';
        server = await added(xrayIssuedServerJson());
        access = IssuedAccess(
          serverId: 'a',
          containerName: server.containers.single.containerName,
          clientId: _uuid,
        );
        await container
            .read(staleAccessesControllerProvider.notifier)
            .add(access);
      });

      Future<void> again(ShareController controller) =>
          controller.shareExisting(
            server: server,
            resent: [
              (
                container: server.containers.single,
                client: const ServerClient(clientId: _uuid, name: 'Phone'),
                isOwn: false,
              ),
            ],
            accessName: 'Phone',
          );

      Future<bool> waiting() async =>
          (await container.read(staleAccessesControllerProvider.future))
              .holds(access);

      test('leaves it waiting for a file nobody saw', () async {
        await leaving(again);

        expect(await waiting(), isTrue);
      });

      test('seen to the end, it waits no longer', () async {
        container.listen(shareControllerProvider, (_, _) {});

        await again(container.read(shareControllerProvider.notifier));

        expect(container.read(shareControllerProvider).value, isNotNull);
        expect(await waiting(), isFalse);
      });

      test('one name on several protocols is one key, each under its own '
          'limit', () async {
        final both = twoContainerServerJson();
        final [awg, xray] = both['containers']! as List<Object?>;
        server = await added({
          ...both,
          'containers': [
            awg,
            {
              'container': 'amnezia-ssxray',
              'ssxray': (xray! as Map<String, Object?>)['xray'],
            },
            xray,
          ],
        });
        session
          ..containerFiles[clientsTablePath(
            DockerContainer.awg,
          )] = encodeClientsTable(const [
            ServerClient(clientId: 'held', name: 'Phone', paused: true),
            ServerClient(
              clientId: 'live',
              name: 'Phone',
              limit: AccessLimit(rateKbits: 1000),
            ),
          ])
          ..containerFiles[clientsTablePath(
            DockerContainer.xray,
          )] = encodeClientsTable(const [
            ServerClient(
              clientId: 'someone',
              name: 'Phone',
              limit: AccessLimit(rateKbits: 2000),
            ),
          ]);
        final tables = {...session.containerFiles};
        await container
            .read(issuedConfigsControllerProvider.notifier)
            .remember(
              const IssuedAccess(
                serverId: 'a',
                containerName: 'amnezia-awg',
                clientId: 'live',
              ),
              server.containers.first,
            );
        container.listen(shareControllerProvider, (_, _) {});
        final controller = container.read(shareControllerProvider.notifier);

        final taken = await controller.share(
          ShareRequest(
            server: server,
            containers: server.containers,
            format: ShareFormat.amnezia,
            clientName: 'Phone',
          ),
        );
        if (taken == null) fail('The name was free');
        expect(taken.resendable.map((resent) => resent.client?.clientId), [
          'live',
          null,
          'someone',
        ]);
        await controller.shareExisting(
          server: server,
          resent: taken.resendable,
          accessName: taken.name,
        );

        final payload = container.read(shareControllerProvider).value;
        final key = decodeServer(
          id: 'received',
          json: jsonDecode(
            utf8.decode(decodeVpnLink(payload!.text)!),
          ) as Map<String, Object?>,
        );
        expect(
          [
            for (final received in key.containers)
              (received.containerName, received.keyLimit?.rateKbits),
          ],
          [
            ('amnezia-awg', 1000),
            ('amnezia-ssxray', null),
            ('amnezia-xray', 2000),
          ],
        );
        expect(session.containerFiles, tables);
      });
    });

    test('full access closes quietly', () async {
      final key = await generateSshAccessKey(comment: 'test');
      final server = (await added(amneziaServerJson())).copyWith(
        credentials: ServerCredentials(
          userName: 'root',
          secretData: key.privateKeyPem,
        ),
      );

      await expectLater(
        leaving(
          (controller) =>
              controller.shareFullAccess(server, passphrase: 'phrase'),
        ),
        completes,
      );
    });
  });
}
