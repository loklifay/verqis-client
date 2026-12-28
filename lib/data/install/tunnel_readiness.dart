import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'docker_output.dart';
import 'legacy_names.dart';

const AppLogger _logger = AppLogger('install');

/// Where `start.sh` leaves what `awg-quick up` said, as the container runs with
/// `--log-driver none`. An image an older client built leaves it under the
/// legacy directory.
const String tunnelStartupLog = '$verqisDirectory/startup.log';

/// `up` takes well under a second on a server where it works at all.
const int _interfaceWaitSeconds = 10;

/// A running container is not a running tunnel: a host module too old for the
/// configured parameters refuses `up` and leaves the container idling.
Future<void> awaitTunnelInterface({
  required SshSession session,
  required DockerContainer container,
}) async {
  final interface = containerPathsOf(container).interface;
  final runtime = await session.runtime();
  final waited = await session.run(
    '${runtime.exec(container.wireName)} sh -c '
    "'attempt=0; while [ \$attempt -lt $_interfaceWaitSeconds ]; do "
    '${runtime.interfaceShown(interface)} > /dev/null 2>&1 && exit 0; '
    "attempt=\$((attempt + 1)); sleep 1; done; exit 1'",
  );
  if (waited.exitCode == 0) return;

  await _noteStartupLog(session, container);
  throw const ServerFailure(ServerFailureReason.tunnelNotStarted);
}

/// `syncconf` answers success for a file the interface never took, so the
/// interface itself is asked.
Future<void> ensurePeerApplied({
  required SshSession session,
  required DockerContainer container,
  required String publicKey,
}) async {
  final paths = containerPathsOf(container);
  final runtime = await session.runtime();
  final shown = await session.run(
    '${runtime.exec(container.wireName)} sh -c '
    "'${paths.binary} show ${paths.interface} peers | grep -qxF \"$publicKey\"'",
  );
  if (shown.exitCode == 0) return;

  await _noteStartupLog(session, container);
  throw const ServerFailure(ServerFailureReason.peerNotApplied);
}

Future<void> _noteStartupLog(
  SshSession session,
  DockerContainer container,
) async {
  var text = await session.readTextFromContainer(
    container.wireName,
    tunnelStartupLog,
  );
  if (text.isEmpty) {
    text = await session.readTextFromContainer(
      container.wireName,
      legacyPathOf(tunnelStartupLog),
    );
  }
  final tail = dockerFailureTail(text);
  _logger.warning(
    tail.isEmpty
        ? '${container.wireName}: ${containerPathsOf(container).interface} '
              'is down and $tunnelStartupLog is empty'
        : '${container.wireName}: $tunnelStartupLog:\n${tail.join('\n')}',
  );
}
