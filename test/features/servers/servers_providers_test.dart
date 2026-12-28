import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/storage/servers_repository.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';

Server _server(String id, String name) => decodeServer(
  id: id,
  json: amneziaServerJson(name: name),
);

void main() {
  late InMemorySecureStore store;
  late ProviderContainer container;

  setUp(() {
    store = InMemorySecureStore();
    container = ProviderContainer(
      overrides: [secureStoreProvider.overrideWith((ref) async => store)],
    );
  });

  tearDown(() => container.dispose());

  ServersController servers() =>
      container.read(serversControllerProvider.notifier);

  Future<ServersSnapshot> stored() async =>
      switch (await ServersRepository(store).load()) {
        Success(:final value) => value,
        Failure(:final failure) => fail('unreadable: $failure'),
      };

  test('two edits begun on one reading both land', () async {
    await container.read(serversControllerProvider.future);
    await servers().add(_server('a', 'First'));
    await servers().add(_server('b', 'Second'));

    await Future.wait([
      servers().rename('a', 'First renamed'),
      servers().rename('b', 'Second renamed'),
    ]);

    final names = ['First renamed', 'Second renamed'];
    expect((await stored()).servers.map((server) => server.name), names);
    expect(
      container
          .read(serversControllerProvider)
          .requireValue
          .servers
          .map((server) => server.name),
      names,
    );
  });

  test(
    'an edit after a keychain that came back keeps what was stored',
    () async {
      await store.save({
        StorageKeys.serversList: [
          {...encodeServer(_server('a', 'Stored')), storedServerIdKey: 'a'},
        ],
      });
      store.loadFailure = const StorageFailure(
        StorageFailureReason.keychainUnavailable,
      );
      final opened = await container.read(serversControllerProvider.future);
      expect(opened.storageFailure, isNotNull);
      expect(opened.servers, isEmpty);

      store.loadFailure = null;
      expect(
        await servers().add(_server('b', 'Imported')),
        isA<Success<void>>(),
      );

      expect((await stored()).servers.map((server) => server.id), ['a', 'b']);
      final shown = container.read(serversControllerProvider).requireValue;
      expect(shown.storageFailure, isNull);
      expect(shown.servers.map((server) => server.id), ['a', 'b']);
    },
  );

  test('undoing a move gives a server its place and its pin back', () async {
    await container.read(serversControllerProvider.future);
    for (final id in ['a', 'b', 'c', 'd']) {
      await servers().add(_server(id, id));
    }
    await servers().change(
      (stored) => stored.withCatalog(
        const ServerCatalog([
          GroupEntry(
            ServerGroup(
              id: 'work',
              name: 'Work',
              serverIds: ['a', 'b', 'c'],
              pinned: {'a', 'b'},
            ),
          ),
          ServerEntry('d'),
        ]),
      ),
    );
    final before = (await stored()).catalog;

    final moved = await servers().moveServers(
      ['b', 'c'],
      (groupId: null, index: 0),
    );
    expect((await stored()).catalog.groupWithId('work')?.pinned, {'a'});
    if (moved case Success(:final value)) await servers().putServersBack(value);

    expect((await stored()).catalog, before);
  });

  test('undoing a deletion gives a server its pin back', () async {
    await container.read(serversControllerProvider.future);
    await servers().add(_server('a', 'First'));
    final group = await servers().createGroup('Work', serverId: 'a');
    if (group case Success(:final value)) {
      await servers().setPinned(value, 'a', pinned: true);
    }
    final before = (await stored()).catalog;

    final repository = ServersRepository(store);
    final server = (await stored()).servers.single;
    await repository.remove('a');
    await repository.putBack(server, place: before.placeOf('a')!, active: true);

    expect((await stored()).catalog, before);
    expect(before.groups.single.pinned, {'a'});
  });

  test('an edit while the keychain stays silent writes nothing', () async {
    await store.save({
      StorageKeys.serversList: [
        {...encodeServer(_server('a', 'Stored')), storedServerIdKey: 'a'},
      ],
    });
    store.loadFailure = const StorageFailure(
      StorageFailureReason.keychainUnavailable,
    );
    await container.read(serversControllerProvider.future);
    final saves = store.saves;

    expect(await servers().add(_server('b', 'Imported')), isA<Failure<void>>());

    expect(store.saves, saves);
    store.loadFailure = null;
    expect((await stored()).servers.map((server) => server.id), ['a']);
  });
}
