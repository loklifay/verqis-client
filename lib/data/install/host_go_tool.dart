import '../../core/errors.dart';
import '../ssh/ssh_session.dart';
import 'docker_output.dart';
import 'patch_host_hooks.dart';

/// A Go tool compiled on the machine from the sources the app carries, left
/// there as `<directory>/<name>`. The host needs only Docker for it.
final class HostGoTool {
  const HostGoTool({
    required this.name,
    required this.package,
    required this.builtMarker,
  });

  static const String builderImage = 'docker.io/library/golang:1.27.5-alpine';

  final String name;

  /// The main package among the sources.
  final String package;

  /// Printed once the binary is in place.
  final String builtMarker;

  Future<void> build(
    SshSession session, {
    required String directory,
    required Map<String, String> sources,
  }) async {
    await session.run('sudo rm -rf $directory/src');
    for (final entry in sources.entries) {
      await writeHostFile(
        session,
        '$directory/src/${entry.key}',
        entry.value,
        mode: '0644',
      );
    }
    final built = await session.run(_buildCommand(directory));
    if (!built.stdout.contains(builtMarker)) {
      throw containerBuildFailure('${built.stdout}\n${built.stderr}') ??
          const ServerFailure(ServerFailureReason.dockerFailed);
    }
  }

  /// `-p 1`: a parallel build is killed halfway on a 1 GB machine.
  String _buildCommand(String directory) =>
      'sudo docker run --rm -v $directory/src:/src -w /src '
      '-e CGO_ENABLED=0 -e GOTOOLCHAIN=local '
      '$builderImage go build -p 1 -trimpath -ldflags="-s -w" '
      '-o /src/$name.bin $package < /dev/null 2>&1 '
      '&& sudo install -m 0755 $directory/src/$name.bin $directory/$name '
      '&& sudo rm -f $directory/src/$name.bin '
      '&& echo $builtMarker';
}
