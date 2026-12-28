import 'package:meta/meta.dart';

import '../../domain/server/server.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/subscription.dart';
import 'subscription_body.dart';

/// A subscription's servers after an update, in the provider's order.
@immutable
final class SubscriptionMerge {
  const SubscriptionMerge({
    required this.servers,
    required this.nodes,
    required this.changes,
  });

  final List<Server> servers;

  final SubscriptionChanges changes;

  /// By server id. A server kept past its removal keeps its last record.
  final Map<String, SubscriptionNode> nodes;
}

/// A server is found by its connection parameters, then by the name the
/// provider last gave it. Local changes stay, the connection is the provider's.
/// [keep] is a server with a live session, kept even if the provider dropped it.
SubscriptionMerge mergeSubscription({
  required List<Server> current,
  required Map<String, SubscriptionNode> nodes,
  required List<SubscribedServer> fresh,
  required String Function() newId,
  String? keep,
}) {
  final byIdentity = <String, Server>{};
  final byName = <String, Server>{};
  for (final server in current) {
    final node = nodes[server.id];
    if (node == null) continue;
    byIdentity.putIfAbsent(node.identity, () => server);
    byName.putIfAbsent(node.name, () => server);
  }

  final taken = <String>{};
  final matched = <SubscribedServer, Server>{};
  for (final candidate in fresh) {
    final found = byIdentity[candidate.identity];
    if (found != null && taken.add(found.id)) matched[candidate] = found;
  }
  for (final candidate in fresh) {
    if (matched.containsKey(candidate)) continue;
    final found = byName[candidate.server.name];
    if (found != null && taken.add(found.id)) matched[candidate] = found;
  }

  final servers = <Server>[];
  final records = <String, SubscriptionNode>{};
  var added = 0;
  var changed = 0;
  for (final candidate in fresh) {
    final arrived = candidate.server;
    final old = matched[candidate];
    final Server server;
    if (old == null) {
      added += 1;
      server = _withIcon(arrived, id: newId(), icon: flagOfName(arrived.name));
    } else {
      final before = nodes[old.id];
      if (before?.identity != candidate.identity) changed += 1;
      final renamedHere = before == null || old.name != before.name;
      final iconHere = before == null || old.icon != flagOfName(before.name);
      server = Server(
        id: old.id,
        name: renamedHere ? old.name : arrived.name,
        hostName: arrived.hostName,
        containers: _keepingEntries(arrived.containers, old.containers),
        defaultContainerName: arrived.defaultContainerName,
        dns1: old.dns1,
        dns2: old.dns2,
        icon: iconHere ? old.icon : flagOfName(arrived.name),
        hidden: old.hidden,
        knock: old.knock,
        fallbackScope: old.fallbackScope,
        namesOnDeviceUntil: old.namesOnDeviceUntil,
        raw: arrived.raw,
      );
    }
    servers.add(server);
    records[server.id] = SubscriptionNode(
      identity: candidate.identity,
      name: arrived.name,
    );
  }

  String? kept;
  for (final server in current) {
    if (server.id != keep || taken.contains(server.id)) continue;
    servers.add(server);
    kept = server.id;
    final node = nodes[server.id];
    if (node != null) records[server.id] = node;
  }
  return SubscriptionMerge(
    servers: servers,
    nodes: records,
    changes: SubscriptionChanges(
      added: added,
      changed: changed,
      removed: current.where((server) => !taken.contains(server.id)).length,
      kept: kept,
    ),
  );
}

Server _withIcon(Server server, {required String id, ChosenIcon? icon}) =>
    Server(
      id: id,
      name: server.name,
      hostName: server.hostName,
      containers: server.containers,
      defaultContainerName: server.defaultContainerName,
      icon: icon,
      raw: server.raw,
    );

/// The entries chosen here for a container survive the provider sending it
/// again.
List<ContainerConfig> _keepingEntries(
  List<ContainerConfig> arrived,
  List<ContainerConfig> old,
) => [
  for (final container in arrived)
    switch (old
        .where((kept) => kept.containerName == container.containerName)
        .firstOrNull) {
      final ContainerConfig kept => container.copyWith(
        clientEntry: kept.clientEntry,
        middleHops: kept.middleHops,
        spareEntry: kept.spareEntry,
      ),
      null => container,
    },
];
