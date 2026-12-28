/// Pressing the icon blurs the panel before the press arrives, so acting on
/// the press that dismissed the panel would reopen it.
final class TrayClicks {
  TrayClicks({required this.echoTime, Duration Function()? clock})
    : _clock = clock ?? _sinceStart;

  final Duration echoTime;
  final Duration Function() _clock;

  Duration? _dismissed;

  static final Stopwatch _uptime = Stopwatch()..start();
  static Duration _sinceStart() => _uptime.elapsed;

  void panelDismissed() => _dismissed = _clock();

  /// False for the press that dismissed the panel.
  bool takeMenu() {
    final dismissed = _dismissed;
    _dismissed = null;
    return dismissed == null || _clock() - dismissed >= echoTime;
  }
}
