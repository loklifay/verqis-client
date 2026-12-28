import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/multihop.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../config/multihop_codec.dart';
import '../ssh/script_registry.dart';
import '../ssh/ssh_session.dart';
import 'clients_table.dart';
import 'issue_access.dart';
import 'multihop_link.dart';
import 'patches/multihop_patch.dart';
import 'patches/outbound_address_patch.dart';
import 'server_patch.dart';

const AppLogger _logger = AppLogger('multihop');

/// The caller owns the session.
typedef ChainEnd = ({
  SshSession session,
  Server server,
  ContainerConfig container,
});

/// Marks the exit's row of the link with the entry id, so revoking can warn.
const String multihopEntryKey = 'multihopEntry';

enum MultihopRemoval {
  done,

  /// The exit was unreachable, so the link's access is still on it.
  exitStillHoldsAccess,
}

/// Whether the exit still holds the access the chain rests on.
enum MultihopExitHalf { present, gone, unknown }

final class MultihopProbe {
  const MultihopProbe({
    required this.state,
    required this.health,
    required this.exitHalf,
  });

  final ServerPatchState state;
  final MultihopLinkHealth health;
  final MultihopExitHalf exitHalf;
}

/// Issues the exit's access first, then patches the entry. If the entry fails,
/// the access is revoked before rethrowing.
Future<MultihopLink> enableChain(
  ChainEnd entry,
  ChainEnd exit, {
  required List<String> addresses,
  required DateTime now,
  ChainStay stay = ChainStay.none,
  ScriptRegistry scripts = const ScriptRegistry(),
  ServerPatchRunner runner = const ServerPatchRunner(),
}) async {
  final exitDocker = _dockerOf(exit);
  final issued = await issueAndRegisterClient(
    session: exit.session,
    scripts: scripts,
    container: exitDocker,
    hostName: endpointAddressOf(exit.server, exit.container),
    serverConfig: exit.container.protocolConfig,
    name: 'MultiHop: ${entry.server.name}',
    now: now,
    userData: {multihopEntryKey: entry.server.id},
  );

  final clientId = issued.clientId;
  final parts = hopPartsOf(issued.config);
  final address = parts.address;
  if (clientId == null || address == null) {
    throw const ConfigFailure(ConfigFailureReason.malformed);
  }

  final link = MultihopLink(
    exitServerId: exit.server.id,
    exitContainer: exit.container.containerName,
    exitClientId: clientId,
    address: address,
    config: parts.config,
    signatures: parts.signatures,
    packetCost: parts.cost,
    addresses: addresses,
    stay: stay,
  );

  try {
    await runner.apply(const MultihopPatch(), _contextOf(entry, link));
  } on Object {
    await _revoke(exit, exitDocker, clientId);
    rethrow;
  }
  return link;
}

/// The entry first, then the exit's access, the reverse of [enableChain].
Future<MultihopRemoval> disableChain(ChainEnd entry, ChainEnd? exit) async {
  final link = decodeMultihop(
    entry.container.settingsOfPatch(ServerPatchId.multihop),
  );
  await const ServerPatchRunner().remove(
    const MultihopPatch(),
    _contextOf(entry, link),
  );

  if (link == null) return MultihopRemoval.done;
  if (exit == null) return MultihopRemoval.exitStillHoldsAccess;
  try {
    await _revoke(exit, _dockerOf(exit), link.exitClientId);
  } on Object catch (error, stackTrace) {
    _logger.warning('Revoking the link on the exit failed', error, stackTrace);
    return MultihopRemoval.exitStillHoldsAccess;
  }
  return MultihopRemoval.done;
}

/// Reapplies without dropping sessions: `syncconf` leaves the peer in place.
Future<MultihopLink> setChainScope(
  ChainEnd entry,
  List<String> addresses, {
  required ChainStay stay,
  ServerPatchRunner runner = const ServerPatchRunner(),
}) async {
  final link = decodeMultihop(
    entry.container.settingsOfPatch(ServerPatchId.multihop),
  );
  if (link == null) {
    throw const PatchFailure(PatchFailureReason.chainExitNotChosen);
  }

  final updated = link.going(addresses, stay: stay);
  await runner.apply(const MultihopPatch(), _contextOf(entry, updated));
  return updated;
}

/// Also asks the exit, since revoking the link there leaves the entry looking
/// applied.
Future<MultihopProbe> probeChain(
  ChainEnd entry,
  ChainEnd? exit, {
  required DateTime now,
}) async {
  const patch = MultihopPatch();
  final link = decodeMultihop(
    entry.container.settingsOfPatch(ServerPatchId.multihop),
  );
  final context = _contextOf(entry, link);
  final state = await patch.probe(context);
  final health = state == ServerPatchState.applied
      ? await patch.linkHealth(context)
      : MultihopLinkHealth.down;

  return MultihopProbe(
    state: state,
    health: health,
    exitHalf: await _exitHalf(exit, link, now),
  );
}

Future<MultihopExitHalf> _exitHalf(
  ChainEnd? exit,
  MultihopLink? link,
  DateTime now,
) async {
  if (exit == null || link == null) return MultihopExitHalf.unknown;
  try {
    final clients = await readClients(
      session: exit.session,
      container: _dockerOf(exit),
      now: now,
    );
    return clients.any((client) => client.clientId == link.exitClientId)
        ? MultihopExitHalf.present
        : MultihopExitHalf.gone;
  } on AppFailure catch (failure, stackTrace) {
    _logger.failure(
      'Asking the exit about the link failed',
      failure,
      stackTrace,
    );
    return MultihopExitHalf.unknown;
  }
}

Future<void> _revoke(ChainEnd exit, DockerContainer docker, String clientId) =>
    revokeClient(session: exit.session, container: docker, clientId: clientId);

ServerPatchContext _contextOf(ChainEnd entry, MultihopLink? link) =>
    ServerPatchContext(
      session: entry.session,
      container: entry.container,
      docker: _dockerOf(entry),
      settings: link == null ? const {} : encodeMultihop(link),
    );

DockerContainer _dockerOf(ChainEnd end) {
  final docker = end.container.container;
  if (docker == null) {
    throw const ConfigFailure(ConfigFailureReason.unsupportedProtocol);
  }
  return docker;
}
