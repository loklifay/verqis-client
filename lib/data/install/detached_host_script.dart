import 'dart:async';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/logging/app_logger.dart';
import '../ssh/ssh_session.dart';
import 'legacy_names.dart';
import 'patch_host_hooks.dart';

const AppLogger _logger = AppLogger('install');

const String detachedDirectory = '$verqisDirectory/detached';

String detachedScriptPath(String job) => '$detachedDirectory/$job.sh';

String detachedOutputPath(String job) => '$detachedDirectory/$job.out';

const String _doneMarker = 'verqis_detached';
const String _startedMarker = 'verqis_detached_started';

@immutable
final class DetachedPacing {
  const DetachedPacing({
    this.bound = const Duration(minutes: 3),
    this.poll = const Duration(seconds: 1),
    this.call = const Duration(seconds: 20),
  });

  /// A host script here restarts a container at most twice and checks it
  /// twice, about a minute. The rest lets a tunnel the session rides return.
  final Duration bound;
  final Duration poll;

  /// A connection that died silently never answers a call on its own.
  final Duration call;
}

/// What [script] printed, both streams, once it ran to its end as root on the
/// host apart from [session]. The session is reopened until
/// [DetachedPacing.bound] passes, then [SshFailureReason.connectionLost] or timeout.
Future<String> runDetachedOnHost(
  SshSession session, {
  required String job,
  required String script,
  DetachedPacing pacing = const DetachedPacing(),
}) async {
  final token = newLocalId(8);
  await writeHostFile(
    session,
    detachedScriptPath(job),
    detachedWrapper(job, script),
    mode: '0700',
  );

  final elapsed = Stopwatch()..start();
  var connected = await _launched(session, job, token, pacing);
  var retry = pacing.poll;
  while (true) {
    if (connected) {
      try {
        final text = await readHostFile(
          session,
          detachedOutputPath(job),
        ).timeout(pacing.call);
        if (detachedOutput(text, token) case final String output) {
          return output;
        }
      } on Object catch (error) {
        if (!_dropped(error)) rethrow;
        _logger.info('The session dropped while $job ran on the host');
        connected = false;
      }
    }
    if (elapsed.elapsed >= pacing.bound) {
      throw SshFailure(
        connected ? SshFailureReason.timeout : SshFailureReason.connectionLost,
      );
    }
    await Future<void>.delayed(connected ? pacing.poll : retry);
    if (connected) continue;
    try {
      await session.reconnect();
      connected = true;
      retry = pacing.poll;
    } on Object catch (error) {
      if (!_dropped(error)) rethrow;
      retry = retry * 2 > pacing.poll * 8 ? pacing.poll * 8 : retry * 2;
    }
  }
}

/// Whether the session is still up. A drop may have come before or after the
/// script started, which only its output can tell.
Future<bool> _launched(
  SshSession session,
  String job,
  String token,
  DetachedPacing pacing,
) async {
  try {
    final answer = await session
        .run(detachedLaunchCommand(job, token))
        .timeout(pacing.call);
    if (!_hasLine(answer.output, '$_startedMarker=$token')) {
      _logger.warning('The host did not start $job');
      throw const SshFailure(SshFailureReason.commandFailed);
    }
    return true;
  } on Object catch (error) {
    if (!_dropped(error)) rethrow;
    _logger.info('The session dropped as $job started on the host');
    return false;
  }
}

bool _dropped(Object error) => switch (error) {
  TimeoutException() => true,
  SshFailure(
    reason: SshFailureReason.connectionLost ||
        SshFailureReason.unreachable ||
        SshFailureReason.timeout,
  ) =>
    true,
  _ => false,
};

/// The output is moved into place whole, so a reader never sees half of it,
/// and ends with the token the launch passed, so one left by an earlier run
/// is never taken for this one's.
@visibleForTesting
String detachedWrapper(String job, String script) {
  final out = detachedOutputPath(job);
  final body = script.endsWith('\n') ? script : '$script\n';
  return '''
out=$out
rm -f "\$out"
(
$body) > "\$out.part" 2>&1 < /dev/null
echo "$_doneMarker=\$1" >> "\$out.part"
mv -f "\$out.part" "\$out"
''';
}

/// Out of the session's cgroup under systemd, whose logind may kill what a
/// closed session leaves. Elsewhere out of its process group, or deaf to its
/// hangup.
@visibleForTesting
String detachedLaunchCommand(String job, String token) {
  final script = detachedScriptPath(job);
  final run = '/bin/sh $script $token';
  return 'sudo sh -c ${quoteForShell('if [ -d /run/systemd/system ] && '
  'systemd-run --quiet --unit=verqis-detached-$token $run '
  '> /dev/null 2>&1; then :; else '
  'if command -v setsid > /dev/null 2>&1; then detach=setsid; '
  'else detach=nohup; fi; '
  '\$detach $run > /dev/null 2>&1 < /dev/null & fi; '
  'echo $_startedMarker=$token')}';
}

/// What the run that [token] names printed, or null until it has finished.
@visibleForTesting
String? detachedOutput(String text, String token) {
  final lines = text.split('\n');
  final end = lines.indexWhere((line) => line.trim() == '$_doneMarker=$token');
  return end < 0 ? null : lines.take(end).map((line) => '$line\n').join();
}

bool _hasLine(String output, String line) =>
    output.split('\n').any((each) => each.trim() == line);
