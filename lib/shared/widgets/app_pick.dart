import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// What a press on a row does to picking out, by the keys held with it.
enum AppPickGesture {
  /// Picks or unpicks the row while picking out, acts on it otherwise.
  tap,

  /// Ctrl, or Cmd: picks or unpicks the row, and starts picking out.
  toggle,

  /// Shift: every row from the last one picked without it.
  range,
}

AppPickGesture appPickGesture() {
  final keyboard = HardwareKeyboard.instance;
  if (keyboard.isShiftPressed) return AppPickGesture.range;
  if (keyboard.isControlPressed || keyboard.isMetaPressed) {
    return AppPickGesture.toggle;
  }
  return AppPickGesture.tap;
}

/// Where a range starts: the row last picked without Shift. The range runs
/// to the lead, the row a Shift press or arrow reached last, and replaces the
/// range before it. A Shift press outside the list of the last press is a toggle.
final class AppPickAnchor<T> {
  T? _anchor;
  T? _lead;
  List<T> _order = const [];

  /// Picked apart from the range.
  Set<T> _base = const {};

  /// What this anchor answered last: anything else was picked from outside,
  /// as by Ctrl+A, and all of it stays.
  Set<T> _answered = const {};

  /// [current] null means picking out starts with this press.
  Set<T> pick(Set<T>? current, T item, AppPickGesture gesture, List<T> order) {
    final picked = {...?current};
    final anchor = _anchor;
    final from = anchor == null ? -1 : order.indexOf(anchor);
    final to = order.indexOf(item);
    if (gesture == AppPickGesture.range && from >= 0 && to >= 0) {
      _order = order;
      return _ranged(picked, from, to);
    }
    _anchor = item;
    _lead = item;
    _order = order;
    if (!picked.remove(item)) picked.add(item);
    return _answer(_base = picked);
  }

  /// Shift+Up or Shift+Down: the lead moves [step] rows along the list of
  /// the last press. Null with nothing to move from.
  Set<T>? extend(Set<T>? current, int step) {
    final anchor = _anchor;
    final lead = _lead;
    if (current == null || anchor == null || lead == null) return null;
    final from = _order.indexOf(anchor);
    final at = _order.indexOf(lead);
    if (from < 0 || at < 0) return null;
    return _ranged(current, from, (at + step).clamp(0, _order.length - 1));
  }

  Set<T> _ranged(Set<T> current, int from, int to) {
    if (!setEquals(current, _answered)) _base = current;
    _lead = _order[to];
    final (start, end) = from <= to ? (from, to) : (to, from);
    return _answer({..._base, ..._order.sublist(start, end + 1)});
  }

  Set<T> _answer(Set<T> picked) => _answered = picked;
}

/// A click with Ctrl, Cmd or Shift held, on a row whose own tap does
/// something else or nothing: a plain press passes through untouched.
class AppModifierClicks extends StatefulWidget {
  const AppModifierClicks({
    required this.onClick,
    required this.child,
    super.key,
  });

  final ValueChanged<AppPickGesture> onClick;
  final Widget child;

  @override
  State<AppModifierClicks> createState() => _AppModifierClicksState();
}

class _AppModifierClicksState extends State<AppModifierClicks> {
  ({int pointer, Offset at, AppPickGesture gesture})? _press;

  void _down(PointerDownEvent event) {
    final gesture = appPickGesture();
    _press = event.buttons == kPrimaryButton && gesture != AppPickGesture.tap
        ? (pointer: event.pointer, at: event.position, gesture: gesture)
        : null;
  }

  void _up(PointerUpEvent event) {
    final press = _press;
    _press = null;
    if (press == null || press.pointer != event.pointer) return;
    if ((event.position - press.at).distance > kTouchSlop) return;
    widget.onClick(press.gesture);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerUp: _up,
    onPointerCancel: (_) => _press = null,
    child: widget.child,
  );
}
