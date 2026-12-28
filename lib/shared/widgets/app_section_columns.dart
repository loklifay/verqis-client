import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../app/theme/tokens/tokens.dart';
import 'app_screen.dart';

/// The blocks of a long screen: one column, or two where the window has room.
/// Each block goes to the shorter column, an [AppSectionSpan] across both. The
/// first blocks rise into place in turn.
class AppSectionColumns extends StatefulWidget {
  const AppSectionColumns({required this.blocks, this.gap, super.key})
    : _columns = 2;

  /// One column however wide the window, for blocks that read as one run.
  const AppSectionColumns.single({required this.blocks, this.gap, super.key})
    : _columns = 1;

  /// Narrower than this a line of a block wraps more than it reads.
  static const double minColumnWidth = 520;

  /// Two columns of the screen's usual width and the gap between them, as
  /// wide as [AppScreen.wide] lets the body be.
  static const double maxWidth = 2 * AppScreen.defaultContentWidth + 16;

  /// Beyond this many the rest stand still: a long cascade is a wait.
  static const int cascadeLength = 8;

  final List<Widget> blocks;

  /// Between blocks, down a column and across. `spacing.lg` by default.
  final double? gap;

  final int _columns;

  @override
  State<AppSectionColumns> createState() => _AppSectionColumnsState();
}

class _AppSectionColumnsState extends State<AppSectionColumns>
    with SingleTickerProviderStateMixin {
  late final AnimationController _cascade = AnimationController(vsync: this);
  bool _started = false;

  /// How many blocks the cascade was timed for. A later one stands in place.
  int _steps = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final motion = context.motion;
    final steps = math.min(
      widget.blocks.length,
      AppSectionColumns.cascadeLength,
    );
    if (motion.isInstant || steps == 0) {
      _cascade.value = 1;
      return;
    }
    _steps = steps;
    _cascade.duration = motion.listItem + motion.listStagger * (steps - 1);
    unawaited(_cascade.forward());
  }

  @override
  void dispose() {
    _cascade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final total = _cascade.duration ?? Duration.zero;
    return _Masonry(
      gap: widget.gap ?? context.spacing.lg,
      columns: widget._columns,
      // A block is a group of its own, so the arrows leave it only once through.
      children: [
        for (final (index, block) in widget.blocks.indexed)
          _Placement(
            spans: block is AppSectionSpan,
            child: FocusTraversalGroup(
              child: index >= _steps || total == Duration.zero
                  ? block
                  : _Rise(
                      cascade: _cascade,
                      span: Interval(
                        (motion.listStagger * index).inMicroseconds /
                            total.inMicroseconds,
                        (motion.listStagger * index + motion.listItem)
                                .inMicroseconds /
                            total.inMicroseconds,
                        curve: motion.decelerate,
                      ),
                      lift: context.spacing.md,
                      child: block,
                    ),
            ),
          ),
      ],
    );
  }
}

/// A block of [AppSectionColumns] that stands across both columns, below
/// everything placed before it: what the blocks after it are read against.
class AppSectionSpan extends StatelessWidget {
  const AppSectionSpan({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class _Placement extends ParentDataWidget<_MasonryParentData> {
  const _Placement({required this.spans, required super.child});

  final bool spans;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _MasonryParentData;
    if (data.spans == spans) return;
    data.spans = spans;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => _Masonry;
}

/// Fading in while rising by [lift] into place, over its [span] of the
/// cascade.
class _Rise extends AnimatedWidget {
  const _Rise({
    required this.cascade,
    required this.span,
    required this.lift,
    required this.child,
  }) : super(listenable: cascade);

  final Animation<double> cascade;
  final Curve span;
  final double lift;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final value = span.transform(cascade.value);
    return Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, lift * (1 - value)),
        child: child,
      ),
    );
  }
}

class _Masonry extends MultiChildRenderObjectWidget {
  const _Masonry({
    required this.gap,
    required this.columns,
    required super.children,
  });

  final double gap;
  final int columns;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMasonry(gap, columns);

  @override
  void updateRenderObject(BuildContext context, _RenderMasonry renderObject) =>
      renderObject
        ..gap = gap
        ..columns = columns;
}

class _MasonryParentData extends ContainerBoxParentData<RenderBox> {
  bool spans = false;
}

class _RenderMasonry extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _MasonryParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _MasonryParentData> {
  _RenderMasonry(this._gap, this._columns);

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  int _columns;
  set columns(int value) {
    if (value == _columns) return;
    _columns = value;
    markNeedsLayout();
  }

  int _columnsFor(double width) =>
      _columns > 1 && width >= 2 * AppSectionColumns.minColumnWidth + _gap
      ? 2
      : 1;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MasonryParentData) {
      child.parentData = _MasonryParentData();
    }
  }

  @override
  void performLayout() {
    size = _arrange(constraints, place: true, (child, column) {
      child.layout(column, parentUsesSize: true);
      return child.size;
    });
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => _arrange(
    constraints,
    place: false,
    (child, column) => child.getDryLayout(column),
  );

  /// [measure] lays a child out or only asks its size. Only the real layout
  /// [place]s it.
  Size _arrange(
    BoxConstraints constraints,
    Size Function(RenderBox child, BoxConstraints column) measure, {
    required bool place,
  }) {
    final width = constraints.maxWidth;
    final columns = _columnsFor(width);
    final columnWidth = (width - _gap * (columns - 1)) / columns;
    final column = BoxConstraints.tightFor(width: columnWidth);
    final heights = List<double>.filled(columns, 0);
    final begun = List<bool>.filled(columns, false);
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as _MasonryParentData;
      if (data.spans && columns > 1) {
        final childSize = measure(child, BoxConstraints.tightFor(width: width));
        final bottom = heights.reduce(math.max);
        final top = begun.any((begun) => begun) && childSize.height > 0
            ? bottom + _gap
            : bottom;
        if (place) data.offset = Offset(0, top);
        if (childSize.height > 0) {
          heights.fillRange(0, columns, top + childSize.height);
          begun.fillRange(0, columns, true);
        }
        child = data.nextSibling;
        continue;
      }
      final index = columns == 1 || heights[0] <= heights[1] ? 0 : 1;
      final childSize = measure(child, column);
      final empty = childSize.height == 0;
      final top = begun[index] && !empty
          ? heights[index] + _gap
          : heights[index];
      if (place) data.offset = Offset(index * (columnWidth + _gap), top);
      if (!empty) {
        heights[index] = top + childSize.height;
        begun[index] = true;
      }
      child = data.nextSibling;
    }
    return constraints.constrain(Size(width, heights.reduce(math.max)));
  }

  @override
  double computeMinIntrinsicHeight(double width) => _stacked(width, min: true);

  @override
  double computeMaxIntrinsicHeight(double width) => _stacked(width, min: false);

  /// One column's worth: an estimate above the real two-column height, never
  /// below it.
  double _stacked(double width, {required bool min}) {
    var height = 0.0;
    var count = 0;
    var child = firstChild;
    while (child != null) {
      height += min
          ? child.getMinIntrinsicHeight(width)
          : child.getMaxIntrinsicHeight(width);
      count++;
      child = (child.parentData! as _MasonryParentData).nextSibling;
    }
    return height + _gap * math.max(0, count - 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
