import 'package:verqis_client/domain/server/premium_account.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/server/subscription.dart';

ServerCatalog _catalog() => const ServerCatalog([
  ServerEntry('a'),
  GroupEntry(ServerGroup(id: 'work', name: 'Work', serverIds: ['b', 'c'])),
  ServerEntry('d'),
]);

/// The top level as text: `a`, `[work: b c]`.
List<String> _rows(ServerCatalog catalog) => [
  for (final entry in catalog.entries)
    switch (entry) {
      ServerEntry(:final serverId) => serverId,
      GroupEntry(:final group) => '[${group.id}: ${group.serverIds.join(' ')}]',
    },
];

void main() {
  group('reading', () {
    test('the servers come out in the order shown, groups opened', () {
      expect(_catalog().serverIds, ['a', 'b', 'c', 'd']);
    });

    test('a server is found in its group and at its place', () {
      final catalog = _catalog();

      expect(catalog.groupOf('c')?.id, 'work');
      expect(catalog.groupOf('a'), isNull);
      expect(catalog.placeOf('c'), (groupId: 'work', index: 1));
      expect(catalog.placeOf('d'), (groupId: null, index: 2));
      expect(catalog.placeOf('z'), isNull);
    });

    test('the groups of every server agree with asking one at a time', () {
      const catalog = ServerCatalog([
        GroupEntry(ServerGroup(id: 'work', name: 'Work', serverIds: ['b'])),
        GroupEntry(
          ServerGroup(id: 'home', name: 'Home', serverIds: ['b', 'c']),
        ),
        ServerEntry('a'),
      ]);

      final groups = catalog.groupsByServer();

      for (final id in ['a', 'b', 'c', 'z']) {
        expect(groups[id]?.id, catalog.groupOf(id)?.id, reason: id);
      }
    });

    test('the places of every server agree with asking one at a time', () {
      const catalog = ServerCatalog([
        ServerEntry('a'),
        GroupEntry(ServerGroup(id: 'work', name: 'Work', serverIds: ['b'])),
        GroupEntry(
          ServerGroup(id: 'home', name: 'Home', serverIds: ['b', 'c']),
        ),
        ServerEntry('d'),
      ]);

      final places = catalog.placesByServer();

      for (final id in ['a', 'b', 'c', 'd', 'z']) {
        expect(places[id], catalog.placeOf(id), reason: id);
      }
    });
  });

  group('the end of paid time', () {
    final now = DateTime.utc(2026, 10, 13, 12);

    test('warns within three days and from the end on, never before', () {
      expect(expiryNoticeAt(null, now), isNull);
      expect(expiryNoticeAt(now.add(const Duration(days: 4)), now), isNull);
      expect(
        expiryNoticeAt(now.add(const Duration(days: 3)), now),
        ExpiryNotice.soon,
      );
      expect(expiryNoticeAt(now, now), ExpiryNotice.ended);
    });

    test('a Premium group ends when its account says', () {
      final ends = DateTime.utc(2027, 4, 19);

      expect(
        ServerGroup(
          id: 'premium',
          name: 'Premium',
          source: PremiumSource(account: PremiumAccount(endsAt: ends)),
        ).expiresAt,
        ends,
      );
      expect(
        const ServerGroup(
          id: 'premium',
          name: 'Premium',
          source: PremiumSource(),
        ).expiresAt,
        isNull,
      );
    });
  });

  group('normalizing', () {
    test('an empty layout lays the servers out flat in their order', () {
      expect(_rows(ServerCatalog.empty.normalizedFor(['x', 'y'])), ['x', 'y']);
    });

    test('a server it does not know goes to the end', () {
      expect(_rows(_catalog().normalizedFor(['a', 'b', 'c', 'd', 'e'])), [
        'a',
        '[work: b c]',
        'd',
        'e',
      ]);
    });

    test('a server that is gone leaves, and its empty group stays', () {
      expect(_rows(_catalog().normalizedFor(['a', 'd'])), [
        'a',
        '[work: ]',
        'd',
      ]);
    });

    test('a server named twice keeps its first place', () {
      const catalog = ServerCatalog([
        GroupEntry(ServerGroup(id: 'g', name: 'G', serverIds: ['a'])),
        ServerEntry('a'),
        GroupEntry(ServerGroup(id: 'g', name: 'Again', serverIds: ['b'])),
      ]);

      expect(_rows(catalog.normalizedFor(['a', 'b'])), ['[g: a]', 'b']);
    });
  });

  group('editing', () {
    test('a removed group leaves its servers where it stood', () {
      expect(_rows(_catalog().withoutGroup('work')), ['a', 'b', 'c', 'd']);
    });

    test('a server moves into a group at the index given', () {
      expect(_rows(_catalog().withServerAt('a', (groupId: 'work', index: 1))), [
        '[work: b a c]',
        'd',
      ]);
    });

    test('a server moves to the top level at the index read after it left', () {
      expect(_rows(_catalog().withServerAt('b', (groupId: null, index: 0))), [
        'b',
        'a',
        '[work: c]',
        'd',
      ]);
    });

    test('a group that is not there sends the server to the end', () {
      expect(_rows(_catalog().withServerAt('a', (groupId: 'gone', index: 0))), [
        '[work: b c]',
        'd',
        'a',
      ]);
    });

    test('out of its group, a server stands right after it', () {
      expect(_rows(_catalog().withServerOutOfGroup('c')), [
        'a',
        '[work: b]',
        'c',
        'd',
      ]);
      expect(_catalog().withServerOutOfGroup('a'), _catalog());
    });

    test('a group moves among the servers like any row', () {
      final group = _catalog().groupWithId('work')!;

      expect(_rows(_catalog().withEntryAt(GroupEntry(group), 0)), [
        '[work: b c]',
        'a',
        'd',
      ]);
      expect(_rows(_catalog().withEntryAt(const ServerEntry('d'), 0)), [
        'd',
        'a',
        '[work: b c]',
      ]);
    });

    test('servers moved together stand side by side in the order given', () {
      expect(
        _rows(
          _catalog().withServersAt(['d', 'b'], (groupId: 'work', index: 1)),
        ),
        ['a', '[work: c d b]'],
      );
      expect(
        _rows(_catalog().withServersAt(['c', 'a'], (groupId: null, index: 1))),
        ['[work: b]', 'c', 'a', 'd'],
      );
    });

    test('servers go back where they stood, wherever they were moved', () {
      const catalog = ServerCatalog([
        ServerEntry('a'),
        ServerEntry('b'),
        GroupEntry(
          ServerGroup(id: 'work', name: 'Work', serverIds: ['c', 'd']),
        ),
        ServerEntry('e'),
        ServerEntry('f'),
      ]);
      final stood = catalog.standing(['f', 'c', 'e', 'z']);

      for (final place in const [
        (groupId: null, index: 0),
        (groupId: null, index: 9),
        (groupId: 'work', index: 1),
      ]) {
        expect(
          _rows(
            catalog
                .withServersAt(['f', 'c', 'e'], place)
                .withServersBack(stood),
          ),
          _rows(catalog),
          reason: '$place',
        );
      }
    });

    test('servers whose folder is gone go back to the end', () {
      expect(
        _rows(
          _catalog().withServersBack(const [
            (id: 'x', place: (groupId: 'gone', index: 0), pinned: true),
            (id: 'y', place: (groupId: 'work', index: 1), pinned: false),
          ]),
        ),
        ['a', '[work: b y c]', 'd', 'x'],
      );
    });

    test('grouped servers make a group where the first of them stood', () {
      const home = ServerGroup(id: 'home', name: 'Home');

      expect(_rows(_catalog().withServersGrouped(home, ['d', 'a'])), [
        '[home: a d]',
        '[work: b c]',
      ]);
      expect(_rows(_catalog().withServersGrouped(home, ['d', 'c'])), [
        'a',
        '[work: b]',
        '[home: c d]',
      ]);
    });

    test('a new group goes to the end and a change keeps its servers', () {
      final catalog = _catalog()
          .withGroup(const ServerGroup(id: 'home', name: 'Home'))
          .updateGroup('work', (group) => group.copyWith(name: 'Office'));

      expect(_rows(catalog), ['a', '[work: b c]', 'd', '[home: ]']);
      expect(catalog.groupWithId('work')?.name, 'Office');
    });
  });

  group('pinning', () {
    ServerCatalog pinned() => _catalog().updateGroup(
      'work',
      (group) => group.copyWith(serverIds: ['c', 'b'], pinned: {'c'}),
    );

    test('the pinned come first, each part in its own order', () {
      const group = ServerGroup(
        id: 'g',
        name: 'G',
        serverIds: ['a', 'b', 'c', 'd'],
        pinned: {'d', 'b'},
      );

      expect(group.pinnedFirst(group.serverIds, (id) => id), [
        'b',
        'd',
        'a',
        'c',
      ]);
    });

    test('the order shown puts the pinned servers of a group first', () {
      final catalog = _catalog().updateGroup(
        'work',
        (group) => group.copyWith(pinned: {'c'}),
      );

      expect(catalog.serverIds, ['a', 'c', 'b', 'd']);
    });

    test('a server dragged above the pinned stays below them', () {
      expect(_rows(pinned().withServerAt('a', (groupId: 'work', index: 0))), [
        '[work: c a b]',
        'd',
      ]);
    });

    test('servers put back keep the pin their group still holds', () {
      final catalog = _catalog().updateGroup(
        'work',
        (group) => group.copyWith(serverIds: ['c'], pinned: {'b', 'c'}),
      );

      final back = catalog.withServersBack(const [
        (id: 'x', place: (groupId: 'work', index: 0), pinned: false),
        (id: 'b', place: (groupId: 'work', index: 1), pinned: false),
      ]);

      expect(_rows(back), ['a', '[work: b c x]', 'd']);
      expect(back.groupWithId('work')?.pinned, {'b', 'c'});
    });

    test('a server moved within its group stays pinned', () {
      final catalog = _catalog().updateGroup(
        'work',
        (group) =>
            group.copyWith(serverIds: ['c', 'b', 'a'], pinned: {'c', 'b'}),
      );

      final moved = catalog.withServerAt('c', (groupId: 'work', index: 1));

      expect(moved.groupWithId('work')?.serverIds, ['b', 'c', 'a']);
      expect(moved.groupWithId('work')?.pinned, {'b', 'c'});
    });

    test('a server leaving its group leaves its pin behind', () {
      final catalog = pinned().withServerOutOfGroup('c').withServerAt('c', (
        groupId: 'work',
        index: 1,
      ));

      expect(catalog.groupWithId('work')?.pinned, isEmpty);
    });
  });
}
