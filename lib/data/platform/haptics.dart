import 'package:flutter/services.dart';

enum AppHaptic { press, connected, paused, failed, selection }

/// Two beats for a failure, so a hand in a pocket tells it from arriving.
Future<void> vibrate(AppHaptic haptic) async {
  switch (haptic) {
    case AppHaptic.press:
      await HapticFeedback.lightImpact();
    case AppHaptic.selection:
      await HapticFeedback.selectionClick();
    case AppHaptic.connected:
    case AppHaptic.paused:
      await HapticFeedback.mediumImpact();
    case AppHaptic.failed:
      await HapticFeedback.heavyImpact();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await HapticFeedback.heavyImpact();
  }
}
