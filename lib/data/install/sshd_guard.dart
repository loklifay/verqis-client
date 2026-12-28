import '../../core/errors.dart';
import '../ssh/ssh_session.dart';

/// A timer on the machine that undoes an edit of sshd by itself: the app or
/// its network can die between the edit and the proof, and nothing else would.
final class SshdGuard {
  const SshdGuard(this.unit);

  /// The transient systemd unit, one per kind of edit, so two never collide.
  final String unit;

  static const Duration delay = Duration(seconds: 180);

  String get _clear =>
      'sudo systemctl stop $unit.timer $unit.service >/dev/null 2>&1; '
      'sudo systemctl reset-failed $unit.timer $unit.service >/dev/null 2>&1; ';

  /// Prints `armed` only once the timer stands. A guard left by a run that
  /// died is replaced. [revert] runs inside single quotes, one line per command.
  String armCommand(String revert) {
    assert(!revert.contains("'"), 'The revert is single-quoted for the timer');
    final joined = revert.trim().replaceAll('\n', '; ');
    return '${_clear}sudo systemd-run --quiet '
        '--unit=$unit '
        '--on-active=${delay.inSeconds} '
        "/bin/sh -c '$joined' && echo armed\n";
  }

  /// Prints `unarmed` only once no timer is left to fire.
  String get standDownCommand =>
      '${_clear}systemctl is-active --quiet $unit.timer || echo unarmed\n';

  Future<void> arm(SshSession session, String revert) async {
    final result = await session.run(armCommand(revert));
    if (!_printed(result.output, 'armed')) {
      throw const ServerFailure(ServerFailureReason.sshGuardFailed);
    }
  }

  /// A timer still standing would undo what the app has already saved.
  Future<void> standDown(SshSession session) async {
    final result = await session.run(standDownCommand);
    if (!_printed(result.output, 'unarmed')) {
      throw const ServerFailure(ServerFailureReason.sshGuardFailed);
    }
  }
}

bool _printed(String output, String word) =>
    output.split('\n').any((line) => line.trim() == word);
