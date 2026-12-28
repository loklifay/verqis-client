import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import 'app_drag.dart';
import 'reorder_move.dart';

/// A short run of equal places whose items a hold, or a mouse at once, carries
/// to another place. While one is carried the others stand where the drop
/// would leave them, and a drop outside the run puts it back.
class AppReorderRun extends StatefulWidget {
  const AppReorderRun({
    required this.ids,
    required this.axis,
    required this.extent,
    required this.builder,
    required this.lifted,
    required this.left,
    required this.onMove,
    this.crossExtent,
    super.key,
  });

  /// One per place, stable across a move: what a place is known by while it
  /// travels.
  final List<Object> ids;

  final Axis axis;

  /// Along [axis], per place.
  final double extent;

  /// Across [axis]. Null takes what the parent gives.
  final double? crossExtent;

  final Widget Function(BuildContext context, int index) builder;

  /// The copy under the pointer. Null where the place stays put.
  final Widget? Function(BuildContext context, int index) lifted;

  /// What stands in the place while its item is carried.
  final Widget left;

  final void Function(int from, int to) onMove;

  @override
  State<AppReorderRun> createState() => _AppReorderRunState();
}

class _AppReorderRunState extends State<AppReorderRun> {
  final GlobalKey _run = GlobalKey();
  final ReorderMove _move = ReorderMove();

  @override
  Widget build(BuildContext context) {
    final ids = widget.ids;
    final shown = _move.shown(ids);
    final motion = context.motion;
    // Outside a move the run follows its parent at once, places do not trail.
    final duration = _move.moving ? motion.reorder : Duration.zero;
    final horizontal = widget.axis == Axis.horizontal;
    final length = widget.extent * ids.length;

    return DragTarget<int>(
      onMove: (details) => _over(details.offset),
      onLeave: (_) => setState(_move.leave),
      onAcceptWithDetails: (details) => _drop(details.data),
      builder: (context, _, _) => SizedBox(
        key: _run,
        width: horizontal ? length : widget.crossExtent,
        height: horizontal ? widget.crossExtent : length,
        child: Stack(
          children: [
            for (final (position, id) in shown.indexed)
              _placed(
                key: ValueKey(id),
                duration: duration,
                position: position,
                child: _item(context, ids.indexOf(id)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _placed({
    required Key key,
    required Duration duration,
    required int position,
    required Widget child,
  }) {
    final curve = context.motion.standard;
    final offset = position * widget.extent;
    return widget.axis == Axis.horizontal
        ? AnimatedPositionedDirectional(
            key: key,
            duration: duration,
            curve: curve,
            start: offset,
            top: 0,
            bottom: 0,
            width: widget.extent,
            child: child,
          )
        : AnimatedPositioned(
            key: key,
            duration: duration,
            curve: curve,
            top: offset,
            left: 0,
            right: 0,
            height: widget.extent,
            child: child,
          );
  }

  Widget _item(BuildContext context, int index) {
    final child = widget.builder(context, index);
    final copy = widget.lifted(context, index);
    if (copy == null) return child;
    final feedback = FractionalTranslation(
      translation: const Offset(-0.5, -0.5),
      child: copy,
    );
    return AppMouseDraggable<int>(
      data: index,
      feedback: feedback,
      childWhenDragging: widget.left,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => _lift(index),
      onDragEnd: (_) => _land(),
      child: AppHeldDraggable<int>(
        data: index,
        feedback: feedback,
        childWhenDragging: widget.left,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        onDragStarted: () => _lift(index),
        onDragEnd: (_) => _land(),
        child: child,
      ),
    );
  }

  void _lift(int index) => setState(() => _move.lift(index));

  void _land() {
    if (_move.carrying) setState(_move.land);
  }

  void _over(Offset pointer) {
    final box = _run.currentContext?.findRenderObject();
    if (box is! RenderBox || !_move.carrying) return;
    final local = box.globalToLocal(pointer);
    final along = widget.axis == Axis.horizontal ? local.dx : local.dy;
    final last = widget.ids.length - 1;
    final slot = (along / widget.extent).floor().clamp(0, last);
    final place =
        widget.axis == Axis.horizontal &&
            Directionality.of(context) == TextDirection.rtl
        ? last - slot
        : slot;
    if (place != _move.to) setState(() => _move.over(place));
  }

  void _drop(int from) {
    final to = _move.drop(widget.ids, from);
    setState(() {});
    if (to != null) widget.onMove(from, to);
  }
}
