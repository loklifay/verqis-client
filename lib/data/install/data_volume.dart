import '../../core/errors.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../ssh/ssh_session.dart';

/// The named volume `run_container.sh` mounts over the container's key
/// directory, so the keys outlive a rebuild.
String? _dataVolumeOf(DockerContainer container) =>
    container == DockerContainer.xray ? '${container.wireName}-data' : null;

/// One line, since host scripts are split per line. Retried because the volume
/// stays in use for a moment after `docker rm`.
String _removeDataVolumeCommand(String volume) =>
    'for attempt in 1 2 3 4 5; do '
    'sudo docker volume rm -f $volume > /dev/null 2>&1 && break; sleep 1; '
    'done; sudo docker volume ls -q --filter name=^$volume\$';

/// Both on removal and before a fresh install: a volume left behind brings the
/// old keys back, and with them every access revoked since.
Future<void> removeDataVolume(
  SshSession session,
  DockerContainer container,
) async {
  final volume = _dataVolumeOf(container);
  if (volume == null) return;
  final left = await session.run(_removeDataVolumeCommand(volume));
  if (left.stdout.trim().isNotEmpty) {
    throw const ServerFailure(ServerFailureReason.dataVolumeNotRemoved);
  }
}
