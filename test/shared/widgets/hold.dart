import 'package:flutter/gestures.dart' show kPressTimeout;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';

extension HoldToConfirm on WidgetTester {
  /// Presses [finder] for [duration], by default the full [AppHoldButton] hold.
  /// Inside a scrollable the hold is counted from [kPressTimeout].
  Future<void> holdToConfirm(
    Finder finder, {
    Duration duration = AppHoldButton.holdDuration,
  }) async {
    final scrolled = any(
      find.ancestor(of: finder, matching: find.byType(Scrollable)),
    );
    final gesture = await startGesture(getCenter(finder));
    if (scrolled) await pump(kPressTimeout);
    await pump();
    await pump(duration);
    await gesture.up();
    await pump();
  }
}
