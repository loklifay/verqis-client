import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A step of a mark moved from the keyboard or a remote, in steps.
class NudgeIntent extends Intent {
  const NudgeIntent(this.dx, this.dy);

  final int dx;
  final int dy;
}

const LogicalKeyboardKey _left = LogicalKeyboardKey.arrowLeft;
const LogicalKeyboardKey _right = LogicalKeyboardKey.arrowRight;
const LogicalKeyboardKey _up = LogicalKeyboardKey.arrowUp;
const LogicalKeyboardKey _down = LogicalKeyboardKey.arrowDown;

/// With Shift a press moves five steps.
const Map<ShortcutActivator, Intent> nudgeKeys = {
  SingleActivator(_left): NudgeIntent(-1, 0),
  SingleActivator(_right): NudgeIntent(1, 0),
  SingleActivator(_up): NudgeIntent(0, -1),
  SingleActivator(_down): NudgeIntent(0, 1),
  SingleActivator(_left, shift: true): NudgeIntent(-5, 0),
  SingleActivator(_right, shift: true): NudgeIntent(5, 0),
  SingleActivator(_up, shift: true): NudgeIntent(0, -5),
  SingleActivator(_down, shift: true): NudgeIntent(0, 5),
};
