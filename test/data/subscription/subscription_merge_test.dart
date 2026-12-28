import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/subscription/subscription_body.dart';
import 'package:verqis_client/data/subscription/subscription_merge.dart';
import 'package:verqis_client/domain/server/fallback_scope.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/server/subscription.dart';

String _trojan(String password, String name) =>
    'trojan://$password@nl.example.org:443?security=tls#$name';

List<SubscribedServer> _fresh(List<String> links) =>
    parseSubscription(links.join('\n')).servers;

/// The first update: every server new, with ids `n0`, `n1` and so on.
SubscriptionMerge _first(List<String> links) {
  var next = 0;
  return mergeSubscription(
    current: const [],
    nodes: const {},
    fresh: _fresh(links),
    newId: () => 'n${next++}',
  );
}

SubscriptionMerge _again(
  SubscriptionMerge before,
  List<String> links, {
  List<Server>? current,
  String? keep,
}) {
  var next = 100;
  return mergeSubscription(
    current: current ?? before.servers,
    nodes: before.nodes,
    fresh: _fresh(links),
    newId: () => 'n${next++}',
    keep: keep,
  );
}

List<String> _ids(SubscriptionMerge merge) => [
  for (final server in merge.servers) server.id,
];

void main() {
  test('new servers get ids and a flag from their name', () {
    final merge = _first([
      _trojan('a', '%F0%9F%87%A9%F0%9F%87%AA%20Frankfurt'),
      _trojan('b', 'Plain'),
    ]);

    expect(_ids(merge), ['n0', 'n1']);
    expect(merge.servers.first.icon, const FlagIcon('de'));
    expect(merge.servers.last.icon, isNull);
  });

  test('a server found again keeps its id and follows a new order', () {
    final before = _first([_trojan('a', 'A'), _trojan('b', 'B')]);

    final after = _again(before, [_trojan('b', 'B'), _trojan('a', 'A')]);

    expect(_ids(after), ['n1', 'n0']);
  });

  test('a rotated password is found again by the name', () {
    final before = _first([_trojan('a', 'A')]);

    final after = _again(before, [_trojan('rotated', 'A')]);

    expect(_ids(after), ['n0']);
    expect(after.nodes['n0']?.identity, isNot(before.nodes['n0']?.identity));
  });

  test('names resolved on the device stay through a refresh', () {
    final until = DateTime.utc(2026, 11, 28, 12);
    final before = _first([_trojan('a', 'A')]);

    final after = _again(
      before,
      [_trojan('a', 'A')],
      current: [before.servers.single.copyWith(namesOnDeviceUntil: until)],
    );

    expect(after.servers.single.namesOnDeviceUntil, until);
  });

  test('a name changed here stays, one left alone follows the provider', () {
    final before = _first([_trojan('a', 'A'), _trojan('b', 'B')]);
    final edited = [
      before.servers.first.copyWith(
        name: 'Mine',
        hidden: true,
        fallbackScope: FallbackScope.list,
      ),
      before.servers.last,
    ];

    final after = _again(before, [
      _trojan('a', 'A%20renamed'),
      _trojan('b', 'B%20renamed'),
    ], current: edited);

    expect(after.servers.first.name, 'Mine');
    expect(after.servers.first.hidden, isTrue);
    expect(after.servers.first.fallbackScope, FallbackScope.list);
    expect(after.servers.last.name, 'B renamed');
  });

  test('the server a node goes through stays through an update', () {
    final before = _first([_trojan('a', 'A')]);
    final server = before.servers.single;
    const entry = ClientEntry(serverId: 'e', container: 'amnezia-xray');
    const spare = ClientEntry(serverId: 's', container: 'amnezia-xray');
    final chained = server.withContainer(
      server.containers.single.copyWith(clientEntry: entry, spareEntry: spare),
    );

    final after = _again(before, [_trojan('a', 'A')], current: [chained]);

    expect(after.servers.single.containers.single.clientEntry, entry);
    expect(after.servers.single.containers.single.spareEntry, spare);
  });

  test('a flag given by the provider follows it, a chosen icon stays', () {
    final before = _first([
      _trojan('a', '%F0%9F%87%A9%F0%9F%87%AA%20A'),
      _trojan('b', '%F0%9F%87%A9%F0%9F%87%AA%20B'),
    ]);
    final edited = [
      before.servers.first,
      before.servers.last.copyWith(icon: const SymbolIcon(IconSymbol.home)),
    ];

    final after = _again(before, [
      _trojan('a', '%F0%9F%87%B3%F0%9F%87%B1%20A'),
      _trojan('b', '%F0%9F%87%B3%F0%9F%87%B1%20B'),
    ], current: edited);

    expect(after.servers.first.icon, const FlagIcon('nl'));
    expect(after.servers.last.icon, const SymbolIcon(IconSymbol.home));
  });

  test('a server the provider dropped leaves unless a session holds it', () {
    final before = _first([_trojan('a', 'A'), _trojan('b', 'B')]);

    expect(_ids(_again(before, [_trojan('a', 'A')])), ['n0']);
    expect(_ids(_again(before, [_trojan('a', 'A')], keep: 'n1')), ['n0', 'n1']);
  });

  test('the changes count connections, not names', () {
    final before = _first([
      _trojan('a', 'A'),
      _trojan('b', 'B'),
      _trojan('c', 'C'),
      _trojan('d', 'D'),
    ]);

    final after = _again(before, [
      _trojan('a', 'Renamed'),
      _trojan('rotated', 'B'),
      _trojan('e', 'E'),
      _trojan('f', 'F'),
    ], keep: 'n3');

    expect(
      after.changes,
      const SubscriptionChanges(added: 2, changed: 1, removed: 2, kept: 'n3'),
    );
    final later = _again(after, [
      _trojan('a', 'Renamed'),
      _trojan('rotated', 'B'),
      _trojan('e', 'E'),
      _trojan('f', 'F'),
    ]);
    expect(later.changes, const SubscriptionChanges(removed: 1));
  });

  test('a node is equal to one with the same identity and name', () {
    expect(
      const SubscriptionNode(identity: 'x', name: 'n'),
      const SubscriptionNode(identity: 'x', name: 'n'),
    );
  });
}
