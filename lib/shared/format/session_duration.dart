/// `12:43` under an hour, `01:00:00` above it: a countdown is at most an hour,
/// so no leading `00:`.
String formatCountdown(Duration remaining) {
  final left = remaining.isNegative ? Duration.zero : remaining;
  if (left.inHours > 0) return formatSessionDuration(left);
  String pad(int value) => value.toString().padLeft(2, '0');
  return '${pad(left.inMinutes)}:${pad(left.inSeconds.remainder(60))}';
}

/// `01:02:03`.
String formatSessionDuration(Duration elapsed) {
  String pad(int value) => value.toString().padLeft(2, '0');
  final hours = elapsed.inHours;
  final minutes = elapsed.inMinutes.remainder(60);
  final seconds = elapsed.inSeconds.remainder(60);
  return '${pad(hours)}:${pad(minutes)}:${pad(seconds)}';
}
