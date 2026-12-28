import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// While picking out is on: Ctrl+A or Cmd+A picks all, Esc leaves, Shift+Up
/// and Shift+Down move the end of the range. Heard whatever has the focus, but
/// typing, a menu or a dialog keeps the keys.
class AppSelectionKeys extends StatefulWidget {
  const AppSelectionKeys({
    required this.onSelectAll,
    required this.onClose,
    required this.child,
    this.onExtend,
    super.key,
  });

  final VoidCallback onSelectAll;
  final VoidCallback onClose;

  /// Gets -1 for Shift+Up and 1 for Shift+Down. Without it the arrows stay the
  /// list's.
  final ValueChanged<int>? onExtend;
  final Widget child;

  @override
  State<AppSelectionKeys> createState() => _AppSelectionKeysState();
}

class _AppSelectionKeysState extends State<AppSelectionKeys> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    super.dispose();
  }

  bool get _heard {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final focused = FocusManager.instance.primaryFocus?.context;
    return focused?.findAncestorWidgetOfExactType<EditableText>() == null;
  }

  bool _key(KeyEvent event) {
    if (event is KeyUpEvent || !_heard) return false;
    if (_extend(event)) return true;
    if (event is KeyRepeatEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onClose();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyA &&
        (keyboard.isControlPressed || keyboard.isMetaPressed)) {
      widget.onSelectAll();
      return true;
    }
    return false;
  }

  /// Held down, the arrow keeps moving.
  bool _extend(KeyEvent event) {
    final extend = widget.onExtend;
    if (extend == null || !HardwareKeyboard.instance.isShiftPressed) {
      return false;
    }
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (step == 0) return false;
    extend(step);
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
