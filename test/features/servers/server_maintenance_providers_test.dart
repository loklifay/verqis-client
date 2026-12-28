import 'dart:async';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/share/issued_configs.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/server_maintenance_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/share/share_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import 'machine_container.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;
  late ProviderContainer container;

  setUp(() async {
    session = FakeSshSession();
    container = await machineContainer(session);
  });

  group('removing a protocol', () {
    test('one another record still names is refused before the server is '
        'touched', () async {
      final servers = container.read(serversControllerProvider.notifier);
      await container.read(serversControllerProvider.future);
      final home = decodeServer(
        id: 'home',
        json: amneziaServerJson()
          ..['userName'] = 'root'
          ..['password'] = 'secret',
      );
      final exit = decodeServer(
        id: 'exit',
        json: amneziaServerJson(name: 'Tallinn'),
      );
      await servers.add(home);
      await servers.add(
        exit.withContainer(
          exit.containers.single.copyWith(
            clientEntry: const ClientEntry(
              serverId: 'home',
              container: 'amnezia-awg',
            ),
          ),
        ),
      );

      final result = await container
          .read(protocolRemovalControllerProvider.notifier)
          .remove(home, home.containers.single);

      expect(
        result,
        const Failure<void>(ServerFailure(ServerFailureReason.protocolInUse)),
      );
      expect(session.scripts, isEmpty);
      expect(session.commands, isEmpty);
      expect(
        container
            .read(serversControllerProvider)
            .value!
            .servers
            .withId('home')!
            .tunnelContainers,
        hasLength(1),
      );
    });
  });

  group('the accesses of a removed protocol', () {
    late InMemorySecureStore issued;
    late Server server;

    IssuedAccess access(String serverId, String containerName, String id) =>
        IssuedAccess(
          serverId: serverId,
          containerName: containerName,
          clientId: id,
        );

    setUp(() async {
      issued = InMemorySecureStore();
      container = await machineContainer(
        session,
        stores: TestStores(issuedConfigs: issued),
      );
      await container.read(serversControllerProvider.future);
      server = decodeServer(
        id: 'home',
        json: amneziaServerJson()
          ..['userName'] = 'root'
          ..['password'] = 'secret',
      );
      await container.read(serversControllerProvider.notifier).add(server);
    });

    Future<IssuedConfigs> stored() async =>
        switch (await IssuedConfigsRepository(issued).load()) {
          Success(:final value) => value,
          Failure(:final failure) => fail('the store did not load: $failure'),
        };

    test('go in one write, and the others stay', () async {
      final config = server.containers.single;
      final name = config.containerName;
      final others = [
        access('home', '${name}2', 'a'),
        access('other', name, 'a'),
      ];
      final controller = container.read(
        issuedConfigsControllerProvider.notifier,
      );
      for (final id in ['a', 'b', 'c']) {
        await controller.remember(access('home', name, id), config);
      }
      for (final other in others) {
        await controller.remember(other, config);
      }
      final fromConsole = access('other', name, 'console');
      await IssuedConfigsRepository(issued)
          .update((configs) => configs.added(fromConsole, config));
      issued.saves = 0;

      await container
          .read(protocolRemovalControllerProvider.notifier)
          .remove(server, config);

      expect(issued.saves, 1);
      final held = await container.read(issuedConfigsControllerProvider.future);
      for (final configs in [held, await stored()]) {
        expect(configs.accessesOf('home', name), isEmpty);
        expect(others.every(configs.holds), isTrue);
      }
      expect((await stored()).holds(fromConsole), isTrue);
    });

    test('leave the memory even when the disk refuses', () async {
      final config = server.containers.single;
      final kept = access('home', config.containerName, 'a');
      await container
          .read(issuedConfigsControllerProvider.notifier)
          .remember(kept, config);
      issued.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      final removed = await container
          .read(protocolRemovalControllerProvider.notifier)
          .remove(server, config);

      expect(removed, isA<Success<void>>());
      final held = await container.read(issuedConfigsControllerProvider.future);
      expect(held.holds(kept), isFalse);
    });
  });

  group('work whose screen is left', () {
    /// The server answers [work] only after everything nobody listens to went.
    Future<Result<T>> unwatched<T>(Future<Result<T>> Function() work) async {
      final answered = Completer<void>();
      session.hold(RegExp('.'), answered.future);
      final working = work();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      answered.complete();
      return working;
    }

    Future<Server> added() async {
      await container.read(serversControllerProvider.future);
      final server = decodeServer(
        id: 'home',
        json: amneziaServerJson()
          ..['userName'] = 'root'
          ..['password'] = 'secret',
      );
      await container.read(serversControllerProvider.notifier).add(server);
      return server;
    }

    Server? stored() =>
        container.read(serversControllerProvider).value?.servers.withId('home');

    test('a cleared server is recorded as cleared', () async {
      final server = await added();

      final cleared = await unwatched(
        () => container
            .read(serverMaintenanceControllerProvider.notifier)
            .clear(server),
      );

      expect(cleared, isA<Success<void>>());
      expect(stored()?.containers, isEmpty);
    });

    test('a reboot and the tuning say how they went', () async {
      final server = await added();
      ServerMaintenanceController maintenance() =>
          container.read(serverMaintenanceControllerProvider.notifier);

      expect(
        await unwatched(() => maintenance().reboot(server)),
        isA<Success<void>>(),
      );
      expect(
        await unwatched(() => maintenance().applyTuning(server)),
        isA<Success<bool>>(),
      );
    });

    test(
      'a removed protocol takes a slowly read tuning journal along',
      () async {
        container = await machineContainer(
          session,
          stores: TestStores(awgTuning: _SlowStore()),
        );
        final server = await added();

        final removed = await unwatched(
          () => container
              .read(protocolRemovalControllerProvider.notifier)
              .remove(server, server.containers.single),
        );

        expect(removed, isA<Success<void>>());
        expect(stored()?.tunnelContainers, isEmpty);
      },
    );
  });
}

/// Reads as a disk does, after the event loop has turned.
final class _SlowStore implements SecureStore {
  final SecureStore _store = InMemorySecureStore();

  @override
  Future<Result<Map<String, Object?>>> load() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return _store.load();
  }

  @override
  Future<Result<void>> save(Map<String, Object?> entries) =>
      _store.save(entries);

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) => _store.update(change);
}
