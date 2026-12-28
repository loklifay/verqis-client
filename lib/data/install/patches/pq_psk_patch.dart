import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/tunnel_subnets.dart';
import '../../ssh/ssh_session.dart';
import '../../ssh/script_registry.dart';
import '../host_go_tool.dart';
import '../legacy_names.dart';
import '../server_patch.dart';
import 'pq_psk_ledger.dart';

/// Runs the post-quantum peer inside the container: it hands each client an
/// ephemeral peer with an ML-KEM derived preshared key. The binary lives on
/// the host, since a rebuilt container loses it.
final class PqPskPatch implements ServerPatch {
  const PqPskPatch({this.scripts = const ScriptRegistry()});

  final ScriptRegistry scripts;

  static const HostGoTool _peer = HostGoTool(
    name: 'peer',
    package: './peer',
    builtMarker: 'pqpsk-peer-built',
  );

  static const String binaryInContainer = '/usr/local/bin/verqis-pqpsk-peer';

  static String directoryOf(String container) =>
      '$verqisDirectory/pqpsk/$container';

  /// Where the peer listens inside the tunnel, `pqpsk.Port` on the Go side.
  static const int port = 51830;

  @override
  ServerPatchId get id => ServerPatchId.pqPsk;

  @override
  PatchControl get control => PatchControl.toggle;

  /// Only images running `amneziawg-go`, whose UAPI socket the peer speaks.
  @override
  Set<DockerContainer> get containers => const {
    DockerContainer.awg2,
    DockerContainer.awgAlt,
  };

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async =>
      const PatchPrecheck.ready();

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    await _peer.build(
      context.session,
      directory: directoryOf(context.containerName),
      sources: await scripts.pqpskPeer(),
    );
    return PatchApplication(hostHook: hostHook(context));
  }

  static String hostHook(ServerPatchContext context) {
    final container = context.containerName;
    return '''
#!/bin/sh
# Written by the Verqis client: the post-quantum peer.

binary=${directoryOf(container)}/peer
[ -x "\$binary" ] || exit 0
waited=0
while [ "\$(docker inspect -f '{{.State.Running}}' $container 2>/dev/null)" != true ]; do
  waited=\$((waited + 1))
  [ \$waited -ge 60 ] && exit 1
  sleep 1
done
docker exec $container pkill -f $binaryInContainer < /dev/null
docker exec $container mkdir -p $verqisDirectory < /dev/null
docker cp "\$binary" $container:$binaryInContainer < /dev/null || exit 1
docker exec -d $container $binaryInContainer -interface ${context.tunnelInterface} -ledger $pqPskLedgerPath < /dev/null
''';
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    final container = context.containerName;
    await context.session.run(
      'sudo docker exec $container pkill -f $binaryInContainer < /dev/null; '
      'sudo docker exec $container rm -f $binaryInContainer $pqPskLedgerPath '
      '${legacyPathOf(pqPskLedgerPath)} < /dev/null; '
      'sudo rm -rf ${directoryOf(container)} '
      '${legacyPathOf(directoryOf(container))}',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final container = context.containerName;
    final result = await context.session.run(
      'if ! sudo sh -c ${quoteForShell(testEitherPath('-x', '${directoryOf(container)}/peer'))}; '
      'then echo absent; '
      'elif sudo docker exec $container pgrep -f $binaryInContainer '
      '> /dev/null 2>&1 < /dev/null; then echo running; '
      'else echo stopped; fi',
    );
    return switch (result.stdout.trim()) {
      'running' => ServerPatchState.applied,
      'absent' || 'stopped' => ServerPatchState.absent,
      _ => ServerPatchState.unknown,
    };
  }
}

/// The tunnel gateway the peer binds, or null where the server runs none.
Map<String, Object?>? pqPskBlock(ContainerConfig container) {
  if (!container.hasPatch(ServerPatchId.pqPsk)) return null;
  for (final gateway in serverTunnelAddresses(
    container.protocolConfig,
    declared: container.tunnelSubnets,
  )) {
    if (!gateway.contains(':')) {
      return {'address': gateway, 'port': PqPskPatch.port};
    }
  }
  return null;
}
