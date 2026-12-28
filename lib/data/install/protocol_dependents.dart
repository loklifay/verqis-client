import 'package:meta/meta.dart';

import '../../domain/network/trusted_network.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../config/multihop_codec.dart';

/// What keeps a protocol on its server: each is undone where it was made.
sealed class ProtocolDependent {
  const ProtocolDependent();
}

/// [entry] chains out through this protocol.
@immutable
final class ChainExitDependent extends ProtocolDependent {
  const ChainExitDependent(this.entry);

  final Server entry;
}

/// [server] raises its session inside this protocol's.
@immutable
final class ClientEntryDependent extends ProtocolDependent {
  const ClientEntryDependent(this.server);

  final Server server;
}

/// The protocol's own chain holds an access on [exit], which only breaking
/// the chain revokes.
@immutable
final class ChainOutDependent extends ProtocolDependent {
  const ChainOutDependent(this.exit);

  final Server exit;
}

/// A network is given the server, and this is its last way to connect.
@immutable
final class NetworkRuleDependent extends ProtocolDependent {
  const NetworkRuleDependent();
}

List<ProtocolDependent> dependentsOf({
  required Server server,
  required ContainerConfig container,
  required List<Server> servers,
  required List<NetworkServerRule> networkRules,
}) {
  final name = container.containerName;
  bool isThis(String serverId, String containerName) =>
      serverId == server.id && containerName == name;

  final dependents = <ProtocolDependent>[];
  for (final other in servers) {
    for (final candidate in other.tunnelContainers) {
      if (isThis(other.id, candidate.containerName)) continue;
      if (chainExitOf(candidate) case final exit?
          when isThis(exit.serverId, exit.container)) {
        dependents.add(ChainExitDependent(other));
      }
      final entries = [...candidate.hopsBefore, ?candidate.spareEntry];
      if (entries.any((entry) => isThis(entry.serverId, entry.container))) {
        dependents.add(ClientEntryDependent(other));
      }
    }
  }

  if (decodeMultihop(container.settingsOfPatch(ServerPatchId.multihop))
      case final link?) {
    if (servers.withId(link.exitServerId) case final exit?) {
      dependents.add(ChainOutDependent(exit));
    }
  }

  final lastWayIn =
      container.isConnectable &&
      !server.tunnelContainers.any(
        (other) => other.containerName != name && other.isConnectable,
      );
  if (lastWayIn && networkRules.any((rule) => rule.serverId == server.id)) {
    dependents.add(const NetworkRuleDependent());
  }
  return dependents;
}
