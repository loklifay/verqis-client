import 'dart:convert';

import '../../domain/server/port_forwarding.dart';
import '../../domain/server/port_lease.dart';
import '../net/port_mapper_client.dart';
import '../ssh/ssh_session.dart';
import 'patches/port_forwarding_patch.dart';

/// Every port the devices took from the pool, read through the mapper's own
/// control socket. Empty where it does not run.
Future<List<PortLease>> readMapperLeases(
  SshSession session,
  String container,
) async {
  final result = await session.run(
    'sudo docker exec $container ${PortForwardingPatch.mapperInContainer} '
    'list < /dev/null 2>/dev/null || true',
  );
  final Object? decoded;
  try {
    decoded = jsonDecode(result.stdout.trim().isEmpty ? '[]' : result.stdout);
  } on FormatException {
    return const [];
  }
  return [
    if (decoded case final List<Object?> leases)
      for (final lease in leases)
        if (lease case final Map<String, Object?> json)
          if (decodePortLease(json) case final PortLease read) read,
  ];
}

/// False where the device had already let it go.
Future<bool> dropMapperLease(
  SshSession session,
  String container,
  PortLease lease,
) async {
  final transport = lease.protocol == ForwardedProtocol.udp ? 'udp' : 'tcp';
  final result = await session.run(
    'sudo docker exec $container ${PortForwardingPatch.mapperInContainer} '
    'drop $transport ${lease.external} < /dev/null',
  );
  return result.exitCode == 0;
}
