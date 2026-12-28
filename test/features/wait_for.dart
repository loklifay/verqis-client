import 'package:flutter_test/flutter_test.dart';

/// Pumps until [done], for work of another isolate: it takes real time, and how
/// much is the machine's. [reason] names what is waited for in the failure.
Future<void> waitFor(
  WidgetTester tester,
  bool Function() done, {
  String? reason,
}) async {
  final clock = Stopwatch()..start();
  while (!done()) {
    if (clock.elapsed > const Duration(seconds: 20)) {
      fail(
        'Still waiting${reason == null ? '' : ' for $reason'} after '
        '${clock.elapsed.inSeconds} s',
      );
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}
