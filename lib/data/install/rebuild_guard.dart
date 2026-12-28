import '../../core/errors.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../ssh/ssh_session.dart';
import 'tunnel_readiness.dart';

enum GiveBack {
  returned,

  /// Nothing was aside and the container stands under its name.
  neverAside,
  failed,
}

/// What a rebuild on the same machine goes back to: the container it replaces,
/// stopped under another name with its image and its state, so a build that
/// does not come up leaves the server as it was.
abstract interface class RebuildGuard {
  /// Puts back what a rebuild cut off halfway left aside, in place of the new
  /// container, whose accesses may not have come back.
  Future<void> recover(SshSession session, String containerName);

  /// False leaves the container as it was.
  Future<bool> keep(SshSession session, String containerName);

  /// Puts the kept container back under its name, in place of the new one,
  /// which stays where nothing was kept.
  Future<GiveBack> giveBack(SshSession session, String containerName);

  /// Whether the container built again serves what it is for.
  Future<bool> ready(SshSession session, String containerName);

  /// Marks the rebuild finished: [recover] leaves the new container from here
  /// on. Repeating it is harmless.
  Future<bool> settle(SshSession session, String containerName);

  /// Drops what [keep] held, after [settle].
  Future<void> release(SshSession session, String containerName);
}

const String _keptSuffix = '-unfinished';

/// The replaced container of a finished rebuild. Earlier clients kept it under
/// this name from the start, so it proves nothing beside a standing one.
const String _replacedSuffix = '-pre-rebuild';

const String _neverAside = 'never-aside';

final class DockerRebuildGuard implements RebuildGuard {
  DockerRebuildGuard();

  /// The image the kept container ran, removed with it on [release].
  final Map<String, String> _images = <String, String>{};

  @override
  Future<void> recover(SshSession session, String containerName) async {
    final name = quoteForShell(containerName);
    final kept = quoteForShell('$containerName$_keptSuffix');
    final replaced = quoteForShell('$containerName$_replacedSuffix');
    // A bare `inspect` answers for the image of the same name as well.
    await session.run(
      '{ if sudo -n docker container inspect $kept; then '
      'sudo -n docker rm -f $name; '
      'sudo -n docker rename $kept $name && sudo -n docker start $name; '
      'elif ! sudo -n docker container inspect $name; then '
      'sudo -n docker rename $replaced $name && sudo -n docker start $name; '
      'fi; } > /dev/null 2>&1; true',
    );
  }

  @override
  Future<bool> keep(SshSession session, String containerName) async {
    final name = quoteForShell(containerName);
    final kept = quoteForShell('$containerName$_keptSuffix');
    final replaced = quoteForShell('$containerName$_replacedSuffix');
    final image = await session.run(
      "sudo -n docker inspect -f '{{.Image}}' $name",
    );
    if (image.exitCode != 0) return false;
    _images[containerName] = image.stdout.trim();
    // One still aside is what [recover] could not put back: the only copy of its accesses.
    final moved = await session.run(
      '! sudo -n docker container inspect $kept > /dev/null 2>&1 && { '
      'sudo -n docker rm -f $replaced > /dev/null 2>&1; '
      '{ sudo -n docker stop $name > /dev/null && '
      'sudo -n docker rename $name $kept; } || '
      '{ sudo -n docker start $name > /dev/null 2>&1; false; }; }',
    );
    return moved.exitCode == 0;
  }

  @override
  Future<GiveBack> giveBack(SshSession session, String containerName) async {
    final name = quoteForShell(containerName);
    final kept = quoteForShell('$containerName$_keptSuffix');
    final back = await session.run(
      'if sudo -n docker container inspect $kept > /dev/null 2>&1; then '
      'sudo -n docker rm -f $name > /dev/null 2>&1; '
      'sudo -n docker rename $kept $name && sudo -n docker start $name; '
      'else sudo -n docker start $name > /dev/null && echo $_neverAside; fi',
    );
    if (back.exitCode != 0) return GiveBack.failed;
    return back.stdout.trim() == _neverAside
        ? GiveBack.neverAside
        : GiveBack.returned;
  }

  @override
  Future<bool> ready(SshSession session, String containerName) async {
    final name = quoteForShell(containerName);
    final container = DockerContainer.fromWireName(containerName);
    switch (container?.protocol) {
      case VpnProtocol.awg || VpnProtocol.wireGuard when container != null:
        try {
          await awaitTunnelInterface(session: session, container: container);
          return true;
        } on ServerFailure {
          return false;
        }
      case VpnProtocol.xray:
        final serving = await session.run(
          "sudo -n docker exec $name sh -c 'for attempt in 1 2 3 4 5; do "
          "pidof xray > /dev/null 2>&1 && exit 0; sleep 1; done; exit 1'",
        );
        return serving.exitCode == 0;
      default:
        final running = await session.run(
          "sudo -n docker inspect -f '{{.State.Running}}' $name",
        );
        return running.stdout.trim() == 'true';
    }
  }

  @override
  Future<bool> settle(SshSession session, String containerName) async {
    final kept = quoteForShell('$containerName$_keptSuffix');
    final replaced = quoteForShell('$containerName$_replacedSuffix');
    final settled = await session.run(
      'if sudo -n docker container inspect $kept > /dev/null 2>&1; then '
      'sudo -n docker rename $kept $replaced; '
      'else sudo -n docker container inspect $replaced > /dev/null 2>&1; fi',
    );
    return settled.exitCode == 0;
  }

  @override
  Future<void> release(SshSession session, String containerName) async {
    final replaced = quoteForShell('$containerName$_replacedSuffix');
    final image = _images.remove(containerName);
    await session.run(
      'sudo -n docker rm $replaced > /dev/null 2>&1'
      '${image == null || image.isEmpty ? '' : '; sudo -n docker rmi ${quoteForShell(image)} > /dev/null 2>&1'}; '
      'true',
    );
  }
}
