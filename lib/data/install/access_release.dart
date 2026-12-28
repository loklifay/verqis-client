import '../../domain/server/port_lease.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../core/errors.dart';
import '../config/port_forwarding_codec.dart';
import '../ssh/ssh_session.dart';
import 'patches/access_limits_patch.dart';
import 'patches/isolation_patch.dart';
import 'patches/key_expiry_patch.dart';
import 'patches/port_forwarding_patch.dart';
import 'port_mapper_leases.dart';
import 'server_patch.dart';

/// Closes every port that leads to [addresses], with the connections already
/// running through it. Goes ahead of the revoke: once the peer is gone the
/// address is free for the next access. Returns [container] as it now stands.
Future<ContainerConfig> closePortsTo({
  required SshSession session,
  required ContainerConfig container,
  required DockerContainer docker,
  required Iterable<String> addresses,
  ServerPatchRunner runner = const ServerPatchRunner(),
}) async {
  final stored = decodePortForwarding(
    container.settingsOfPatch(ServerPatchId.portForwarding),
  );
  if (!stored.reaches(addresses)) return container;

  final left = stored.without(addresses);
  final updated = await _write(
    runner,
    const PortForwardingPatch(),
    session: session,
    container: container,
    docker: docker,
    settings: left.isEmpty ? null : encodePortForwarding(left),
  );
  if (left.pool.isNotEmpty) {
    await _requireLeasesGone(session, container.containerName, addresses);
  }
  await session.run(_forgetConnections(container.containerName, addresses));
  return updated;
}

/// Takes revoked accesses out of the isolation, the deadlines and the limits,
/// after the revoke: lifted earlier, they would free an access still let in.
Future<ContainerConfig> dropConditionsOf({
  required SshSession session,
  required ContainerConfig container,
  required DockerContainer docker,
  required Set<String> clientIds,
  required Iterable<String> addresses,
  ServerPatchRunner runner = const ServerPatchRunner(),
}) async {
  var updated = container;
  Future<void> write(ServerPatch patch, Map<String, Object?>? settings) async {
    updated = await _write(
      runner,
      patch,
      session: session,
      container: updated,
      docker: docker,
      settings: settings,
    );
  }

  final isolated = decodeIsolatedAddresses(
    container.settingsOfPatch(ServerPatchId.isolation),
  );
  if (isolated.any(addresses.contains)) {
    final left = [
      for (final address in isolated)
        if (!addresses.contains(address)) address,
    ];
    await write(
      const IsolationPatch(),
      left.isEmpty ? null : encodeIsolatedAddresses(left),
    );
  }

  final expiry = container.settingsOfPatch(ServerPatchId.keyExpiry);
  final deadlines = decodeKeyExpiryDeadlines(expiry);
  if (deadlines.keys.any(clientIds.contains)) {
    deadlines.removeWhere((clientId, _) => clientIds.contains(clientId));
    await write(
      const KeyExpiryPatch(),
      deadlines.isEmpty
          ? null
          : encodeKeyExpiry(deadlines, hour: decodeKeyExpiryHour(expiry)),
    );
  }

  final counted = container.settingsOfPatch(ServerPatchId.accessLimits);
  final limits = decodeAccessLimits(counted);
  if (limits.keys.any(clientIds.contains)) {
    final ceiling = decodeContainerCeiling(counted);
    limits.removeWhere((clientId, _) => clientIds.contains(clientId));
    await write(
      const AccessLimitsPatch(),
      limits.isEmpty && ceiling == null
          ? null
          : encodeAccessLimits(limits, ceiling: ceiling),
    );
  }
  return updated;
}

/// Null [settings] take the patch off.
Future<ContainerConfig> _write(
  ServerPatchRunner runner,
  ServerPatch patch, {
  required SshSession session,
  required ContainerConfig container,
  required DockerContainer docker,
  required Map<String, Object?>? settings,
}) async {
  final context = ServerPatchContext(
    session: session,
    container: container,
    docker: docker,
    settings: settings ?? container.settingsOfPatch(patch.id),
  );
  if (settings == null) {
    await runner.remove(patch, context);
    return container.withoutPatch(patch.id);
  }
  return container.withPatch(patch.id, await runner.apply(patch, context));
}

/// The mapper reads the policy at every request and otherwise on a tick, so
/// the reading alone drops the leases the new policy no longer allows.
Future<void> _requireLeasesGone(
  SshSession session,
  String container,
  Iterable<String> addresses,
) async {
  for (final PortLease(:address, :external) in await readMapperLeases(
    session,
    container,
  )) {
    if (!addresses.contains(address)) continue;
    throw PatchFailure(PatchFailureReason.portInUse, detail: '$external');
  }
}

/// In the container's own table, where the second hop is tracked. The image
/// carries no `conntrack`, the machine does.
String _forgetConnections(String container, Iterable<String> addresses) =>
    "sudo sh -c 'pid=\$(docker inspect -f {{.State.Pid}} $container) && "
    'for address in ${addresses.where(_isIpv4).join(' ')}; do '
    'nsenter -t "\$pid" -n conntrack -D --reply-src "\$address"; '
    "done' > /dev/null 2>&1; true";

bool _isIpv4(String address) => !address.contains(':');
