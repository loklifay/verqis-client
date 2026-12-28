import 'dart:async';

/// False when [within] ran out. [easeTo] caps a doubling step.
Future<bool> pollUntil(
  Duration within,
  Duration step,
  FutureOr<bool> Function() ready, {
  Duration? easeTo,
}) async {
  final deadline = DateTime.now().add(within);
  var wait = step;
  while (DateTime.now().isBefore(deadline)) {
    if (await ready()) return true;
    await Future<void>.delayed(wait);
    if (easeTo != null && wait < easeTo) {
      wait = wait * 2;
      if (wait > easeTo) wait = easeTo;
    }
  }
  return false;
}
