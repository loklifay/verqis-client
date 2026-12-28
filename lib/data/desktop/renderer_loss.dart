/// Carries how many restarts in a row a lost graphics device has caused, so a
/// driver that keeps losing it does not restart the window forever.
const String rendererRestartsArgument = '--renderer-restarts';

/// A device lost this soon after a restart counts as the same failure.
const Duration _rendererRestartWindow = Duration(minutes: 2);

const int rendererRestartLimit = 3;

int rendererRestartsOf(List<String> arguments) {
  const prefix = '$rendererRestartsArgument=';
  for (final argument in arguments) {
    if (!argument.startsWith(prefix)) continue;
    return int.tryParse(argument.substring(prefix.length)) ?? 0;
  }
  return 0;
}

/// The count the next copy starts with, or null when none should start.
int? nextRendererRestart({required int restarts, required Duration uptime}) {
  final next = uptime < _rendererRestartWindow ? restarts + 1 : 1;
  return next > rendererRestartLimit ? null : next;
}
