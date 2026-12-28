import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/platform_providers.dart';
import '../widgets/breakpoints.dart';
import 'app_toast.dart';
import 'toast_queue.dart';

/// Raised from anywhere without a [BuildContext]. Toasts stack from the top,
/// past the edge where a route stops the focus: F6 leads there and back, on a
/// television the arrow up from the top of the screen.
class ToastOverlay extends ConsumerStatefulWidget {
  const ToastOverlay({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<ToastOverlay> createState() => _ToastOverlayState();
}

class _ToastOverlayState extends ConsumerState<ToastOverlay> {
  static const SingleActivator _jump = SingleActivator(
    LogicalKeyboardKey.f6,
    includeRepeats: false,
  );

  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'toasts');

  /// What held the focus before the toasts took it.
  FocusNode? _left;

  @override
  void initState() {
    super.initState();
    _scope.addListener(_onScope);
  }

  /// The scope holds the focus itself once the toast that had it is gone.
  void _onScope() {
    if (_scope.hasPrimaryFocus) _leave();
  }

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (_jump.accepts(event, HardwareKeyboard.instance)) {
      final moved = _scope.hasFocus ? _leave() : _enter();
      return moved ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent ||
        !ref.read(deviceTraitsControllerProvider).isTelevision) {
      return KeyEventResult.ignored;
    }
    final moved = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp when !_scope.hasFocus => _enterFromTheTop(),
      LogicalKeyboardKey.arrowDown when _scope.hasFocus =>
        _moves(TraversalDirection.down) || _leave(),
      _ => false,
    };
    return moved ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  bool _moves(TraversalDirection direction) {
    final held = FocusManager.instance.primaryFocus;
    return held != null && held.focusInDirection(direction);
  }

  /// A field keeps its arrows, and only a toast with an action is worth the way.
  bool _enterFromTheTop() {
    final held = FocusManager.instance.primaryFocus?.context;
    if (held == null ||
        held.widget is EditableText ||
        held.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    if (_stop(acting: true) == null) return false;
    return _moves(TraversalDirection.up) || _enter();
  }

  bool _enter() {
    final stop = _stop(acting: true) ?? _stop(acting: false);
    if (stop == null) return false;
    _left = FocusManager.instance.primaryFocus;
    stop.requestFocus();
    return true;
  }

  /// The first button of the uppermost toast, or of the uppermost with an
  /// action.
  FocusNode? _stop({required bool acting}) {
    for (final message in ref.read(toastQueueProvider).visible) {
      if (acting && message.onAction == null) continue;
      for (final node in _scope.traversalDescendants) {
        final toast = node.context?.findAncestorWidgetOfExactType<AppToast>();
        if (toast?.message.id == message.id) return node;
      }
    }
    return null;
  }

  bool _leave() {
    final left = _left;
    _left = null;
    if (left?.context?.mounted ?? false) {
      left?.requestFocus();
    } else {
      _scope.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(toastQueueProvider.select((state) => state.visible), (_, next) {
      if (next.isEmpty && _scope.hasFocus) _leave();
    });
    final visible = ref.watch(
      toastQueueProvider.select((state) => state.visible),
    );
    final spacing = context.spacing;
    final wide = AppLayout.of(context).hasSidebar;

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Stack(
        children: [
          widget.child,
          if (visible.isNotEmpty)
            Positioned(
              // The safe-area inset is counted here, so no `SafeArea` around.
              top: MediaQuery.paddingOf(context).top + spacing.md,
              left: spacing.md,
              right: spacing.md,
              child: Align(
                alignment: wide
                    ? AlignmentDirectional.topEnd
                    : AlignmentDirectional.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: FocusScope(
                    node: _scope,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final message in visible)
                          AppToast(key: ValueKey(message.id), message: message),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
