import 'package:flutter_test/flutter_test.dart' show fail;
import 'package:verqis_client/core/poll.dart';

/// Fails with [what] when [ready] stays false for ten seconds.
Future<void> until(String what, bool Function() ready) async {
  final arrived = await pollUntil(
    const Duration(seconds: 10),
    const Duration(milliseconds: 2),
    ready,
  );
  if (!arrived) fail('Never came: $what');
}
