import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/xray_outbound_migration.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/storage/servers_repository.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/fallback_scope.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../config/config_fixtures.dart';
import 'in_memory_secure_store.dart';

Server _server(String id, String name) => decodeServer(
  id: id,
  json: amneziaServerJson(name: name),
);

ServersSnapshot _snapshot(Result<ServersSnapshot> result) => switch (result) {
  Success(:final value) => value,
  Failure(:final failure) => fail('expected a snapshot, got $failure'),
};

void main() {
  late InMemorySecureStore store;
  late ServersRepository repository;

  setUp(() {
    store = InMemorySecureStore();
    repository = ServersRepository(store);
  });

  test('an empty store has no servers', () async {
    final snapshot = _snapshot(await repository.load());

    expect(snapshot.servers, isEmpty);
    expect(snapshot.activeServer, isNull);
  });

  test('an added server becomes the active one', () async {
    final snapshot = _snapshot(await repository.add(_server('a', 'First')));

    expect(snapshot.servers.single.name, 'First');
    expect(snapshot.activeServerId, 'a');
  });

  test('a server added without activating leaves the choice alone', () async {
    await repository.add(_server('a', 'First'));

    final snapshot = _snapshot(
      await repository.add(_server('b', 'Second'), activate: false),
    );

    expect(snapshot.servers.map((server) => server.id), ['a', 'b']);
    expect(snapshot.activeServerId, 'a');
  });

  test('servers and the active id survive a reload', () async {
    await repository.add(_server('a', 'First'));
    await repository.add(_server('b', 'Second'));

    final reloaded = _snapshot(await ServersRepository(store).load());
    expect(reloaded.servers.map((server) => server.name), ['First', 'Second']);
    expect(reloaded.activeServer!.id, 'b');
    expect(reloaded.servers.first.defaultContainer!.isConnectable, isTrue);
  });

  test('switching the active server keeps the list', () async {
    var snapshot = _snapshot(await repository.add(_server('a', 'First')));
    snapshot = _snapshot(await repository.add(_server('b', 'Second')));

    snapshot = _snapshot(await repository.markActive('a'));

    expect(snapshot.activeServer!.name, 'First');
    expect(_snapshot(await repository.load()).activeServerId, 'a');
  });

  test('renaming changes the name and nothing else', () async {
    await repository.add(_server('a', 'First'));

    await repository.rename('a', 'Renamed');

    final reloaded = _snapshot(await repository.load());
    expect(reloaded.servers.single.name, 'Renamed');
    expect(reloaded.servers.single.hostName, '203.0.113.10');
    expect(reloaded.servers.single.id, 'a');
  });

  test('deleting the active server moves the mark to what is left', () async {
    var snapshot = _snapshot(await repository.add(_server('a', 'First')));
    snapshot = _snapshot(await repository.add(_server('b', 'Second')));

    snapshot = _snapshot(await repository.remove('b'));

    expect(snapshot.servers.single.id, 'a');
    expect(snapshot.activeServerId, 'a');
  });

  test('deleting the last server leaves nothing active', () async {
    await repository.add(_server('a', 'First'));

    final snapshot = _snapshot(await repository.remove('a'));

    expect(snapshot.servers, isEmpty);
    expect(snapshot.activeServerId, isNull);
    expect(snapshot.activeServer, isNull);
  });

  test('a server put back stands where it stood and is active again', () async {
    var snapshot = _snapshot(await repository.add(_server('a', 'First')));
    snapshot = _snapshot(await repository.add(_server('b', 'Second')));
    snapshot = _snapshot(await repository.add(_server('c', 'Third')));
    snapshot = _snapshot(await repository.markActive('b'));
    final removed = snapshot.servers[1];
    snapshot = _snapshot(await repository.remove('b'));

    snapshot = _snapshot(
      await repository.putBack(
        removed,
        place: (groupId: null, index: 1),
        active: true,
      ),
    );

    final reloaded = _snapshot(await repository.load());
    expect([for (final server in reloaded.servers) server.id], ['a', 'b', 'c']);
    expect(reloaded.activeServerId, 'b');
  });

  test('a server already back is not put back twice', () async {
    final server = _server('a', 'First');
    await repository.add(server);
    final saves = store.saves;

    final again = _snapshot(
      await repository.putBack(
        server,
        place: (groupId: null, index: 0),
        active: false,
      ),
    );

    expect(again.servers, hasLength(1));
    expect(store.saves, saves);
  });

  test('the ssh password is stored but never leaves in an export', () async {
    final json = amneziaServerJson()
      ..['userName'] = 'root'
      ..['password'] = 'secret';
    final server = decodeServer(id: 'a', json: json);

    await repository.add(server);

    final reloaded = _snapshot(await repository.load()).servers.single;
    expect(reloaded.credentials!.secretData, 'secret');
    expect(exportServerLink(reloaded), isNot(contains('secret')));
  });

  test(
    'a chosen picture survives a reload and stays out of an export',
    () async {
      final picture = PictureIcon('a' * 64);
      await repository.add(_server('a', 'First'));
      await repository.setIcon('a', picture);

      final reloaded = _snapshot(await repository.load()).servers.single;
      expect(reloaded.icon, picture);
      expect(encodeServer(reloaded).containsKey(serverIconKey), isFalse);
    },
  );

  test('a server kept out of the picker survives a reload', () async {
    await repository.add(_server('a', 'First'));
    await repository.setHidden('a', hidden: true);

    final reloaded = _snapshot(await repository.load()).servers.single;
    expect(reloaded.hidden, isTrue);
    expect(encodeServer(reloaded).containsKey(storedServerHiddenKey), isFalse);
  });

  test('bringing it back writes the flag away again', () async {
    await repository.add(_server('a', 'First'));
    await repository.setHidden('a', hidden: true);
    await repository.setHidden('a', hidden: false);

    expect(_snapshot(await repository.load()).servers.single.hidden, isFalse);
  });

  test(
    'the scope of a walk survives a reload and stays out of an export',
    () async {
      await repository.add(_server('a', 'First'));
      await repository.setFallbackScope('a', FallbackScope.server);

      final reloaded = _snapshot(await repository.load()).servers.single;
      expect(reloaded.fallbackScope, FallbackScope.server);
      expect(
        encodeServer(reloaded).containsKey(storedFallbackScopeKey),
        isFalse,
      );
    },
  );

  test(
    'names resolved on the device survive a reload and stay out of an export',
    () async {
      final until = DateTime.utc(2026, 11, 28, 14, 5);
      await repository.add(_server('a', 'First'));
      await repository.edit(
        'a',
        (server) => server.copyWith(namesOnDeviceUntil: until),
      );

      final reloaded = _snapshot(await repository.load()).servers.single;
      expect(reloaded.namesOnDeviceUntil, until);
      expect(
        encodeServer(reloaded).containsKey(storedNamesOnDeviceKey),
        isFalse,
      );
    },
  );

  test('taking names off the device writes the flag away again', () async {
    await repository.add(_server('a', 'First'));
    await repository.edit(
      'a',
      (server) =>
          server.copyWith(namesOnDeviceUntil: DateTime.utc(2026, 11, 28)),
    );
    await repository.edit(
      'a',
      (server) => server.copyWith(clearNamesOnDevice: true),
    );

    expect(
      _snapshot(await repository.load()).servers.single.namesOnDeviceUntil,
      isNull,
    );
  });

  test('an XRay server stored in a list is written back flat once', () async {
    store = InMemorySecureStore(
      entries: {
        StorageKeys.serversList: [
          xrayIssuedServerJson(document: withLegacyProxies(xrayDocument()))
            ..[storedServerIdKey] = 'a',
        ],
      },
    );
    repository = ServersRepository(store);

    final loaded = _snapshot(await repository.load()).servers.single;
    final stored = _snapshot(await repository.load()).servers.single;

    expect(store.saves, 1);
    for (final server in [loaded, stored]) {
      final config = server.defaultContainer?.protocolConfig;
      expect(
        config is XrayProtocolConfig
            ? jsonDecode(config.clientConfig?.nativeConfig ?? '{}')
            : null,
        xrayDocument(),
      );
    }
  });

  test('a chosen default container survives a reload', () async {
    await repository.add(decodeServer(id: 'a', json: twoContainerServerJson()));
    await repository.setDefaultContainer('a', 'amnezia-xray');

    final reloaded = _snapshot(await repository.load()).servers.single;
    expect(reloaded.defaultContainer?.containerName, 'amnezia-xray');
    expect(reloaded.containers, hasLength(2));
  });

  test('the rules of a container survive a reload with it', () async {
    final server = _server('a', 'First');
    final stored = server.withContainer(
      server.containers.single.copyWith(
        keyBoundRules: const KeyBoundRules(
          issuedBy: 'Office',
          rules: [
            TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
        issuedRules: const KeyBoundRules(apps: ['com.example']),
      ),
    );

    await repository.add(stored);

    final reloaded = _snapshot(await repository.load())
        .servers
        .single
        .containers
        .single;
    expect(reloaded.keyBoundRules.issuedBy, 'Office');
    expect(reloaded.keyBoundRules.rules.single.value, 'ru');
    expect(reloaded.issuedRules.apps, ['com.example']);
  });

  group('moving', () {
    setUp(() async {
      await repository.add(_server('a', 'First'));
      await repository.add(_server('b', 'Second'));
      await repository.add(_server('c', 'Third'));
    });

    test('a server moved down lands where it was dropped', () async {
      final moved = _snapshot(
        await repository.moveServer('a', (groupId: null, index: 2)),
      );

      expect(moved.servers.map((server) => server.id), ['b', 'c', 'a']);
    });

    test('a server moved up lands where it was dropped', () async {
      final moved = _snapshot(
        await repository.moveServer('c', (groupId: null, index: 0)),
      );

      expect(moved.servers.map((server) => server.id), ['c', 'a', 'b']);
    });

    test('the active server stays the active one', () async {
      final moved = _snapshot(
        await repository.moveServer('c', (groupId: null, index: 0)),
      );

      expect(moved.activeServerId, 'c');
      expect(moved.activeServer!.name, 'Third');
    });

    test('the new order survives a reload', () async {
      await repository.moveServer('a', (groupId: null, index: 2));

      final reloaded = _snapshot(await ServersRepository(store).load());
      expect(reloaded.servers.map((server) => server.id), ['b', 'c', 'a']);
    });

    test('a server that is not there changes nothing', () async {
      store.saves = 0;

      final moved = _snapshot(
        await repository.moveServer('zz', (groupId: null, index: 0)),
      );

      expect(moved.servers.map((server) => server.id), ['a', 'b', 'c']);
      expect(store.saves, 0);
    });

    test('a move onto its own place writes nothing', () async {
      store.saves = 0;

      expect(
        _snapshot(await repository.moveServer('b', (groupId: null, index: 1)))
            .servers
            .length,
        3,
      );
      expect(store.saves, 0);
    });

    test('an index past the end lands at the end', () async {
      final moved = _snapshot(
        await repository.moveServer('a', (groupId: null, index: 9)),
      );

      expect(moved.servers.map((server) => server.id), ['b', 'c', 'a']);
    });
  });

  group('groups', () {
    late ServersSnapshot snapshot;

    setUp(() async {
      snapshot = _snapshot(await repository.add(_server('a', 'First')));
      snapshot = _snapshot(await repository.add(_server('b', 'Second')));
      snapshot = _snapshot(await repository.add(_server('c', 'Third')));
      snapshot = _snapshot(
        await repository.createGroup(
          const ServerGroup(id: 'work', name: 'Work'),
          serverId: 'a',
        ),
      );
    });

    test('a group and the order shown survive a reload', () async {
      final reloaded = _snapshot(await ServersRepository(store).load());

      expect(reloaded.catalog.groupWithId('work')?.serverIds, ['a']);
      expect(reloaded.servers.map((server) => server.id), ['b', 'c', 'a']);
    });

    test('the list is stored in the order shown', () async {
      final stored = switch (await store.load()) {
        Success(:final value) => value,
        Failure(:final failure) => fail('the store did not load: $failure'),
      };

      expect(
        [
          for (final entry in stored[StorageKeys.serversList]! as List)
            (entry as Map<String, Object?>)[storedServerIdKey],
        ],
        ['b', 'c', 'a'],
      );
    });

    test('a server added into a group lands at its end', () async {
      final added = _snapshot(
        await repository.add(_server('d', 'Fourth'), groupId: 'work'),
      );

      expect(added.catalog.groupWithId('work')?.serverIds, ['a', 'd']);
      expect(added.activeServerId, 'd');
    });

    test('a deleted group leaves its servers where it stood', () async {
      final deleted = _snapshot(
        await repository.deleteGroup('work', withServers: false),
      );

      expect(deleted.catalog.groups, isEmpty);
      expect(deleted.servers.map((server) => server.id), ['b', 'c', 'a']);
    });

    test('a group deleted with its servers moves the active mark', () async {
      snapshot = _snapshot(await repository.markActive('a'));

      final deleted = _snapshot(
        await repository.deleteGroup('work', withServers: true),
      );

      expect(deleted.servers.map((server) => server.id), ['b', 'c']);
      expect(deleted.activeServerId, 'b');
    });

    test('a group put back stands as it stood with its servers', () async {
      final before = snapshot.catalog;
      final server = snapshot.servers.withId('a')!;
      snapshot = _snapshot(await repository.markActive('a'));
      await repository.deleteGroup('work', withServers: true);

      final back = _snapshot(
        await repository.putGroupBack(
          before,
          servers: [server],
          activeServerId: 'a',
        ),
      );

      expect(back.catalog, before);
      expect(back.activeServerId, 'a');
    });

    test('servers put back stand as they stood, one already back stays '
        'where it is', () async {
      final before = snapshot;
      final removed = [
        for (final (id, active) in [('c', false), ('a', true), ('b', false)])
          (
            server: before.servers.withId(id)!,
            place: before.catalog.placeOf(id)!,
            active: active,
          ),
      ];
      await repository.removeAll({'a', 'b', 'c'});
      await repository.putBackAll([removed.last]);
      store.saves = 0;

      final back = _snapshot(await repository.putBackAll(removed));

      expect(back.catalog, before.catalog);
      expect(back.activeServerId, 'a');
      expect(store.saves, 1);

      await repository.putBackAll(removed);
      expect(store.saves, 1, reason: 'nothing was left to put back');
    });

    test('a server leaves its group to stand right after it', () async {
      final moved = _snapshot(await repository.moveOutOfGroup('a'));

      expect(moved.catalog.groupWithId('work')?.serverIds, isEmpty);
      expect(moved.catalog.placeOf('a'), (groupId: null, index: 3));
    });

    test('a group moves among the servers', () async {
      final moved = _snapshot(await repository.moveGroup('work', 0));

      expect(moved.servers.map((server) => server.id), ['a', 'b', 'c']);
    });

    test('the owners marked with a set on survive a reload, and leave with '
        'their group or server', () async {
      final marked = {'work', const ServerRuleSet('b').key};
      await repository.change(
        (stored) => stored.withOwnersWithSetOn({...marked, 'gone'}),
      );

      expect(
        _snapshot(await ServersRepository(store).load()).ownersWithSetOn,
        marked,
      );

      await repository.deleteGroup('work', withServers: false);
      final left = _snapshot(await repository.remove('b'));
      expect(left.ownersWithSetOn, isEmpty);
    });

    test('marking an owner leaves the list as it was laid out', () async {
      final before = _snapshot(await repository.markActive('b'));

      final marked = _snapshot(
        await repository.change((stored) => stored.withOwnersWithSetOn({})),
      );

      expect(marked.ownersWithSetOn, isEmpty);
      expect(marked.activeServerId, 'b');
      expect(marked.catalog, before.catalog);
      expect(
        marked.servers.map((server) => server.id),
        before.servers.map((server) => server.id),
      );
      expect(marked.withOwnersWithSetOn({'gone'}), same(marked));
    });

    test('no owner marked stays told apart from a list stored before the '
        'marks, which presumes every owner on', () async {
      await repository.change((stored) => stored.withOwnersWithSetOn({}));
      expect(_snapshot(await repository.load()).ownersWithSetOn, isEmpty);

      final stored = switch (await store.load()) {
        Success(:final value) => value,
        Failure(:final failure) => fail('no document: $failure'),
      };
      await store.save({...stored}..remove(StorageKeys.ruleSetsOn));

      expect(_snapshot(await repository.load()).ownersWithSetOn, {
        'work',
        for (final id in ['a', 'b', 'c']) ServerRuleSet(id).key,
      });
    });
  });

  test('a store that cannot be read reports the failure', () async {
    store.loadFailure = const StorageFailure(StorageFailureReason.unreadable);

    expect(await repository.load(), isA<Failure<ServersSnapshot>>());
  });

  test('a write that fails leaves the caller with the failure', () async {
    store.saveFailure = const StorageFailure(StorageFailureReason.writeFailed);

    expect(
      await repository.add(_server('a', 'First')),
      isA<Failure<ServersSnapshot>>(),
    );
  });
}
