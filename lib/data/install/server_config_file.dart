import 'dart:convert';
import 'dart:math';

import '../../core/digest.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../ssh/container_runtime.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';

const AppLogger _logger = AppLogger('server-config');

const int _attempts = 5;

/// Every rewrite of a WireGuard or AmneziaWG server config goes through here.
/// The sweeps of the server edit the same file, so [rewrite] is asked again
/// whenever it changed since it was read. Null leaves the file as it is.
Future<void> rewriteServerConfig(
  SshSession session,
  DockerContainer container,
  String? Function(String config) rewrite,
) async {
  final path = containerPathsOf(container).config;
  final exec = (await session.runtime()).exec(container.wireName);
  Future<String> inContainer(String script) async =>
      (await session.run('$exec sh -c ${quoteForShell(script)}')).stdout.trim();

  for (var attempt = 0; attempt < _attempts; attempt++) {
    // Asked before the text, so a change in between is seen as one.
    final read = await inContainer(_digestOf(path));
    final config = await session.readTextFromContainer(
      container.wireName,
      path,
    );
    if (!_isWhole(config, read)) continue;

    final rewritten = rewrite(config);
    if (rewritten == null) return;

    final staged = _stagedPath(path);
    await session.uploadTextToContainer(container.wireName, rewritten, staged);
    final said = await inContainer(_swapScript(path, staged, read));
    if (said.contains(_written)) return;
    if (!said.contains(_changed)) {
      throw const ServerFailure(ServerFailureReason.dockerFailed);
    }
    _logger.info('the server config changed since it was read, trying again');
  }
  throw const ServerFailure(ServerFailureReason.changedElsewhere);
}

const String _written = 'verqis_config=written';
const String _changed = 'verqis_config=changed';

final Random _random = Random.secure();

/// One per write, so two clients never stage under one name.
String _stagedPath(String path) =>
    '$path.new.${_random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}';

/// A read cut off comes back short or empty, and must not become the file. The
/// digest of a file that is not valid UTF-8 cannot be told from its text.
bool _isWhole(String config, String digest) =>
    digest.isEmpty ||
    config.contains('\uFFFD') ||
    sha256Hex(utf8.encode(config)) == digest;

/// Empty for a missing file. FreeBSD names the tool `sha256`.
String _digestOf(String path) =>
    '{ sha256sum $path 2> /dev/null || sha256 -q $path 2> /dev/null; }'
    ' | cut -c 1-64';

/// Staged beside the file, so the move is atomic. What a write cut off on the
/// way left behind holds the same keys and goes with a later one.
String _swapScript(String path, String staged, String read) {
  final slash = path.lastIndexOf('/');
  return underConfigLock(
    path,
    'if [ "\$(${_digestOf(path)})" != "$read" ]; then '
    'rm -f $staged; echo $_changed; '
    'else chmod 600 $staged && mv -f $staged $path && echo $_written; fi; '
    'find ${path.substring(0, slash)} -name "${path.substring(slash + 1)}.new.*" '
    '-mmin +60 -exec rm -f {} + 2> /dev/null',
  );
}
