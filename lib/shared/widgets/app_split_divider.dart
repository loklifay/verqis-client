import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import 'focus_ring.dart';
import 'nudge_keys.dart';

/// The border two panes share: dragged, moved by arrows while focused, and put
/// back by a double click, Home or Enter. Only reports, its owner stores.
class AppSplitDivider extends StatefulWidget {
  const AppSplitDivider({
    required this.width,
    required this.label,
    required this.resetLabel,
    required this.value,
    required this.lowest,
    required this.highest,
    required this.step,
    required this.valueText,
    required this.onDrag,
    required this.onRelease,
    required this.onSelect,
    required this.onReset,
    super.key,
  });

  /// Of the area that takes the pointer.
  final double width;

  final String label;

  /// The screen reader's name for [onReset].
  final String resetLabel;

  /// Grows as the border moves towards the end pane.
  final int value;
  final int lowest;
  final int highest;

  /// Of one arrow press, five with Shift.
  final int step;

  final String Function(int value) valueText;

  /// Pixels towards the end pane, in the reading direction.
  final ValueChanged<double> onDrag;
  final VoidCallback onRelease;
  final ValueChanged<int> onSelect;
  final VoidCallback onReset;

  @override
  State<AppSplitDivider> createState() => _AppSplitDividerState();
}

class _AppSplitDividerState extends State<AppSplitDivider> {
  bool _hovered = false;
  bool _dragging = false;

  void _nudge(int steps) => widget.onSelect(widget.value + steps * widget.step);

  void _letGo() {
    setState(() => _dragging = false);
    widget.onRelease();
  }

  @override
  Widget build(BuildContext context) {
    final towardsEnd = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    final shown = _hovered || _dragging;

    return Semantics(
      slider: true,
      label: widget.label,
      value: widget.valueText(widget.value),
      increasedValue: widget.valueText(
        math.min(widget.value + widget.step, widget.highest),
      ),
      decreasedValue: widget.valueText(
        math.max(widget.value - widget.step, widget.lowest),
      ),
      onIncrease: () => _nudge(1),
      onDecrease: () => _nudge(-1),
      customSemanticsActions: {
        CustomSemanticsAction(label: widget.resetLabel): widget.onReset,
      },
      child: FocusRing(
        borderRadius: context.radii.smAll,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.resizeColumn,
          onShowHoverHighlight: (hovered) => setState(() => _hovered = hovered),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowLeft): NudgeIntent(-1, 0),
            SingleActivator(LogicalKeyboardKey.arrowRight): NudgeIntent(1, 0),
            SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true):
                NudgeIntent(-5, 0),
            SingleActivator(LogicalKeyboardKey.arrowRight, shift: true):
                NudgeIntent(5, 0),
            SingleActivator(LogicalKeyboardKey.home): ActivateIntent(),
          },
          actions: {
            NudgeIntent: CallbackAction<NudgeIntent>(
              onInvoke: (intent) => _nudge(intent.dx * towardsEnd),
            ),
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) => widget.onReset(),
            ),
          },
          // The slider above speaks for it, or a reader hears scroll actions.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onDoubleTap: widget.onReset,
            onHorizontalDragStart: (_) => setState(() => _dragging = true),
            onHorizontalDragUpdate: (details) =>
                widget.onDrag(details.delta.dx * towardsEnd),
            onHorizontalDragEnd: (_) => _letGo(),
            onHorizontalDragCancel: _letGo,
            child: SizedBox(
              width: widget.width,
              child: Center(
                child: AnimatedContainer(
                  duration: context.motion.listItem,
                  width: FocusRing.width,
                  color: shown ? context.colors.accentText : Colors.transparent,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
