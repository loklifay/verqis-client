import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import 'app_drag.dart';
import 'focus_ring.dart';
import 'reorder_move.dart';

typedef TilePlace = ({int row, int column, int span});

/// Rows of [columns] with no hole: a tile that does not fit what is left of
/// a row starts the next, and the last tile of a row stretches over the rest.
List<TilePlace> placeTiles(List<int> spans, {int columns = 4}) {
  final places = <TilePlace>[];
  var row = 0;
  var column = 0;
  void closeRow() {
    if (column == 0) return;
    final last = places.removeLast();
    places.add((
      row: last.row,
      column: last.column,
      span: columns - last.column,
    ));
    row++;
    column = 0;
  }

  for (final wanted in spans) {
    final span = wanted.clamp(1, columns);
    if (column + span > columns) closeRow();
    places.add((row: row, column: column, span: span));
    column += span;
    if (column == columns) {
      row++;
      column = 0;
    }
  }
  closeRow();
  return places;
}

/// Tiles of one, two or all columns in rows with no hole, whose items a hold,
/// or a mouse at once, carries to another place. A tile of all columns is two
/// rows tall.
class AppReorderGrid extends StatefulWidget {
  const AppReorderGrid({
    required this.ids,
    required this.spans,
    required this.rowHeight,
    required this.builder,
    required this.onMove,
    this.movable = false,
    this.columns = 4,
    this.gap,
    this.dividers,
    this.borderRadius,
    this.moveEarlierLabel,
    this.moveLaterLabel,
    super.key,
  });

  /// One per tile, stable across a move.
  final List<Object> ids;

  /// Columns each tile asks for. The last of a row may get more.
  final List<int> spans;

  final double rowHeight;
  final int columns;

  /// Between tiles and rows, `spacing.sm` when null.
  final double? gap;

  /// Fills the gaps between tiles, which then read as hairlines.
  final Color? dividers;

  /// [span] is what the tile got.
  final Widget Function(BuildContext context, int index, int span) builder;

  final bool movable;

  /// The tiles' own corners, for the ring a keyboard's focus draws.
  final BorderRadius? borderRadius;

  /// What a screen reader offers to move a tile by one place while [movable].
  final String? moveEarlierLabel;
  final String? moveLaterLabel;
  final void Function(int from, int to) onMove;

  @override
  State<AppReorderGrid> createState() => _AppReorderGridState();
}

typedef _Box = ({
  double start,
  double top,
  double width,
  double height,
  int span,
});

class _AppReorderGridState extends State<AppReorderGrid> {
  final GlobalKey _grid = GlobalKey();
  final ReorderMove _move = ReorderMove();
  List<_Box> _boxes = const [];

  /// Lifted from a keyboard or a remote, whose arrows carry it until it is
  /// set down again.
  Object? _carried;

  @override
  Widget build(BuildContext context) {
    final ids = widget.ids;
    final shown = _move.shown(ids);
    final duration = _move.moving ? context.motion.reorder : Duration.zero;
    final gap = widget.gap ?? context.spacing.sm;
    final dividers = widget.dividers;

    return LayoutBuilder(
      builder: (context, constraints) {
        final (:boxes, :height) = _layout(
          shown,
          width: constraints.maxWidth,
          gap: gap,
        );
        _boxes = boxes;
        final grid = SizedBox(
          key: _grid,
          height: height,
          child: Stack(
            children: [
              for (final (position, id) in shown.indexed)
                AnimatedPositionedDirectional(
                  key: ValueKey(id),
                  duration: duration,
                  curve: context.motion.standard,
                  start: boxes[position].start,
                  top: boxes[position].top,
                  width: boxes[position].width,
                  height: boxes[position].height,
                  child: _item(context, ids.indexOf(id), boxes[position]),
                ),
              if (dividers != null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _Dividers(
                        boxes: boxes,
                        gap: gap,
                        color: dividers,
                        textDirection: Directionality.of(context),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
        if (!widget.movable) return grid;
        return DragTarget<int>(
          onMove: (details) => _over(details.offset),
          onLeave: (_) => setState(_move.leave),
          onAcceptWithDetails: (details) => _drop(details.data),
          builder: (context, _, _) => grid,
        );
      },
    );
  }

  ({List<_Box> boxes, double height}) _layout(
    List<Object> order, {
    required double width,
    required double gap,
  }) {
    final columns = widget.columns;
    final cell = (width - gap * (columns - 1)) / columns;
    final asked = [
      for (final id in order) widget.spans[widget.ids.indexOf(id)],
    ];
    final places = placeTiles(asked, columns: columns);
    final rowTops = <int, double>{};
    final rowHeights = <int, double>{};
    for (final (index, place) in places.indexed) {
      final tall = asked[index] >= columns;
      final height = tall ? widget.rowHeight * 2 + gap : widget.rowHeight;
      rowHeights[place.row] = height;
    }
    var top = 0.0;
    final rows = rowHeights.keys.toList()..sort();
    for (final row in rows) {
      rowTops[row] = top;
      top += rowHeights[row]! + gap;
    }
    return (
      boxes: [
        for (final place in places)
          (
            start: (cell + gap) * place.column,
            top: rowTops[place.row]!,
            width: cell * place.span + gap * (place.span - 1),
            height: rowHeights[place.row]!,
            span: place.span,
          ),
      ],
      height: rows.isEmpty ? 0 : top - gap,
    );
  }

  Widget _item(BuildContext context, int index, _Box box) {
    final child = widget.builder(context, index, box.span);
    if (!widget.movable) return child;
    final feedback = SizedBox(
      width: box.width,
      height: box.height,
      child: Material(type: MaterialType.transparency, child: child),
    );
    final left = Opacity(opacity: 0.3, child: child);
    final id = widget.ids[index];
    final (earlier, later) = (widget.moveEarlierLabel, widget.moveLaterLabel);
    final keyed = FocusRing(
      borderRadius: widget.borderRadius,
      child: Focus(
        onKeyEvent: (node, event) =>
            node.hasPrimaryFocus ? _key(id, event) : KeyEventResult.ignored,
        onFocusChange: (focused) {
          if (!focused && _carried == id) setState(() => _carried = null);
        },
        child: Semantics(
          customSemanticsActions: {
            if (earlier != null && index > 0)
              CustomSemanticsAction(label: earlier): () =>
                  _shift(index, index - 1),
            if (later != null && index < widget.ids.length - 1)
              CustomSemanticsAction(label: later): () =>
                  _shift(index, index + 1),
          },
          child: _carried == id
              ? Transform.scale(scale: 1.04, child: child)
              : child,
        ),
      ),
    );
    return AppMouseDraggable<int>(
      data: index,
      feedback: feedback,
      childWhenDragging: left,
      onDragStarted: () => _lift(index),
      onDragEnd: (_) => _land(),
      child: AppHeldDraggable<int>(
        data: index,
        feedback: feedback,
        childWhenDragging: left,
        onDragStarted: () => _lift(index),
        onDragEnd: (_) => _land(),
        child: keyed,
      ),
    );
  }

  static final Set<LogicalKeyboardKey> _liftKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  };

  KeyEventResult _key(Object id, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_liftKeys.contains(key)) {
      if (event is KeyDownEvent) {
        setState(() => _carried = _carried == id ? null : id);
      }
      return KeyEventResult.handled;
    }
    if (_carried != id) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.escape) {
      setState(() => _carried = null);
      return KeyEventResult.handled;
    }
    final from = widget.ids.indexOf(id);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final to = switch (key) {
      LogicalKeyboardKey.arrowLeft => rtl ? from + 1 : from - 1,
      LogicalKeyboardKey.arrowRight => rtl ? from - 1 : from + 1,
      LogicalKeyboardKey.arrowUp => _rowward(from, up: true),
      LogicalKeyboardKey.arrowDown => _rowward(from, up: false),
      _ => null,
    };
    if (to == null) return KeyEventResult.ignored;
    _shift(from, to);
    return KeyEventResult.handled;
  }

  /// To [to] within the grid, the order shown at once while the store follows.
  void _shift(int from, int to) {
    final place = to.clamp(0, widget.ids.length - 1);
    if (place == from) return;
    setState(() => _move.hold(widget.ids, from, place));
    widget.onMove(from, place);
  }

  /// The place in the row above or below nearest across, or the end the row
  /// leads off.
  int? _rowward(int from, {required bool up}) {
    final here = _boxes[from];
    final rows = {
      for (final box in _boxes)
        if (up ? box.top < here.top : box.top > here.top) box.top,
    };
    if (rows.isEmpty) return up ? 0 : _boxes.length - 1;
    final row = up
        ? rows.reduce((a, b) => a > b ? a : b)
        : rows.reduce((a, b) => a < b ? a : b);
    final middle = here.start + here.width / 2;
    int? nearest;
    var distance = double.infinity;
    for (final (position, box) in _boxes.indexed) {
      if (box.top != row) continue;
      final away = (box.start + box.width / 2 - middle).abs();
      if (away < distance) {
        distance = away;
        nearest = position;
      }
    }
    return nearest;
  }

  void _lift(int index) => setState(() => _move.lift(index));

  void _land() {
    if (_move.carrying) setState(_move.land);
  }

  void _over(Offset pointer) {
    final box = _grid.currentContext?.findRenderObject();
    if (box is! RenderBox || !_move.carrying) return;
    var local = box.globalToLocal(pointer);
    if (Directionality.of(context) == TextDirection.rtl) {
      local = Offset(box.size.width - local.dx, local.dy);
    }
    for (final (position, placed) in _boxes.indexed) {
      final rect = Rect.fromLTWH(
        placed.start,
        placed.top,
        placed.width,
        placed.height,
      );
      if (rect.contains(local)) {
        if (position != _move.to) setState(() => _move.over(position));
        return;
      }
    }
  }

  void _drop(int from) {
    final to = _move.drop(widget.ids, from);
    setState(() {});
    if (to != null) widget.onMove(from, to);
  }
}

/// The gaps after each tile that is not last in its row, and under each row
/// but the last.
class _Dividers extends CustomPainter {
  const _Dividers({
    required this.boxes,
    required this.gap,
    required this.color,
    required this.textDirection,
  });

  final List<_Box> boxes;
  final double gap;
  final Color color;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final bottom = boxes.fold<double>(
      0,
      (lowest, box) =>
          box.top + box.height > lowest ? box.top + box.height : lowest,
    );
    for (final box in boxes) {
      final end = box.start + box.width;
      if (end + gap / 2 < size.width) {
        final start = switch (textDirection) {
          TextDirection.ltr => end,
          TextDirection.rtl => size.width - end - gap,
        };
        canvas.drawRect(Rect.fromLTWH(start, box.top, gap, box.height), paint);
      }
      if (box.top + box.height < bottom) {
        canvas.drawRect(
          Rect.fromLTWH(0, box.top + box.height, size.width, gap),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Dividers oldDelegate) =>
      !listEquals(boxes, oldDelegate.boxes) ||
      gap != oldDelegate.gap ||
      color != oldDelegate.color ||
      textDirection != oldDelegate.textDirection;
}
