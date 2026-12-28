import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';

/// A labelled group of settings. The space above it belongs to whoever lays
/// the groups out, not to the label.
class AppSection extends StatelessWidget {
  const AppSection({
    required this.label,
    required this.child,
    this.action,
    this.footnote,
    super.key,
  });

  final String label;
  final Widget child;

  /// A small action at the end of the label's line, such as a measurement.
  /// Its target overhangs the line rather than making it taller, so a group
  /// with an action stands on the same rhythm as one without.
  final Widget? action;

  /// Under [child], usually an `AppHint`.
  final Widget? footnote;

  @override
  Widget build(BuildContext context) {
    final note = footnote;
    final spacing = context.spacing;
    return _SectionLayout(
      inset: spacing.xs,
      gap: spacing.sm,
      label: _LabelText(label: label),
      action: action,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          child,
          if (note != null) ...[SizedBox(height: spacing.sm), note],
        ],
      ),
    );
  }
}

/// A group label standing alone in a screen's column, with the screen's
/// rhythm above it.
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader({required this.title, this.flush = false, super.key});

  final String title;

  /// Without the space above, where the neighbour before it brings its own.
  final bool flush;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(
      top: flush ? 0 : context.spacing.xl,
      start: context.spacing.xs,
      bottom: context.spacing.sm,
    ),
    child: _LabelText(label: title),
  );
}

class _LabelText extends StatelessWidget {
  const _LabelText({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      label,
      style: context.typography.label.copyWith(color: context.colors.textMuted),
    ),
  );
}

enum _SectionSlot { label, action, body }

class _SectionLayout
    extends SlottedMultiChildRenderObjectWidget<_SectionSlot, RenderBox> {
  const _SectionLayout({
    required this.inset,
    required this.gap,
    required this.label,
    required this.action,
    required this.body,
  });

  final double inset;
  final double gap;
  final Widget label;
  final Widget? action;
  final Widget body;

  @override
  Iterable<_SectionSlot> get slots => _SectionSlot.values;

  @override
  Widget? childForSlot(_SectionSlot slot) => switch (slot) {
    _SectionSlot.label => label,
    _SectionSlot.action => action,
    _SectionSlot.body => body,
  };

  @override
  _RenderSectionLayout createRenderObject(BuildContext context) =>
      _RenderSectionLayout(
        inset: inset,
        gap: gap,
        textDirection: Directionality.of(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSectionLayout renderObject,
  ) => renderObject
    ..inset = inset
    ..gap = gap
    ..textDirection = Directionality.of(context);
}

/// The label's line is as tall as its text. The action is centred on it and
/// overhangs above and below, still answering a tap there.
class _RenderSectionLayout extends RenderBox
    with SlottedContainerRenderObjectMixin<_SectionSlot, RenderBox> {
  _RenderSectionLayout({
    required this._inset,
    required this._gap,
    required this._textDirection,
  });

  double _inset;
  set inset(double value) {
    if (value == _inset) return;
    _inset = value;
    markNeedsLayout();
  }

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  RenderBox? get _label => childForSlot(_SectionSlot.label);
  RenderBox? get _action => childForSlot(_SectionSlot.action);
  RenderBox? get _body => childForSlot(_SectionSlot.body);

  /// Where the action stands, overhang included.
  Rect? _actionRect;

  static Offset _offsetOf(RenderBox child) => switch (child.parentData) {
    final BoxParentData data => data.offset,
    _ => Offset.zero,
  };

  static void _place(RenderBox child, Offset offset) {
    if (child.parentData case final BoxParentData data) data.offset = offset;
  }

  double _besideAction(double Function(RenderBox action) width) =>
      switch (_action) {
        final RenderBox action => _gap + width(action),
        null => 0,
      };

  ({double label, double action}) _widths(double width, {required bool dry}) {
    final action = _action;
    final actionWidth = action == null
        ? 0.0
        : (dry
              ? action.getDryLayout(_actionConstraints(width)).width
              : action.size.width);
    return (
      label: math.max(
        0,
        width - _inset - (action == null ? 0 : actionWidth + _gap),
      ),
      action: actionWidth,
    );
  }

  BoxConstraints _actionConstraints(double width) =>
      BoxConstraints(maxWidth: math.max(0, width - _inset));

  Size _computeSize(BoxConstraints constraints, {required bool dry}) {
    final width = constraints.maxWidth;
    final label = _label;
    final body = _body;
    if (!dry) _action?.layout(_actionConstraints(width), parentUsesSize: true);
    final widths = _widths(width, dry: dry);
    final labelConstraints = BoxConstraints(maxWidth: widths.label);
    final labelHeight = label == null
        ? 0.0
        : dry
        ? label.getDryLayout(labelConstraints).height
        : (label..layout(labelConstraints, parentUsesSize: true)).size.height;
    final bodyConstraints = BoxConstraints.tightFor(width: width);
    final bodyHeight = body == null
        ? 0.0
        : dry
        ? body.getDryLayout(bodyConstraints).height
        : (body..layout(bodyConstraints, parentUsesSize: true)).size.height;
    return constraints.constrain(Size(width, labelHeight + _gap + bodyHeight));
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _computeSize(constraints, dry: true);

  @override
  void performLayout() {
    size = _computeSize(constraints, dry: false);
    final ltr = _textDirection == TextDirection.ltr;
    final label = _label;
    final action = _action;
    final body = _body;
    final labelHeight = label?.size.height ?? 0;
    if (label != null) {
      _place(
        label,
        Offset(ltr ? _inset : size.width - _inset - label.size.width, 0),
      );
    }
    if (action != null) {
      final offset = Offset(
        ltr ? size.width - action.size.width : 0,
        (labelHeight - action.size.height) / 2,
      );
      _place(action, offset);
      _actionRect = offset & action.size;
    } else {
      _actionRect = null;
    }
    if (body != null) {
      _place(body, Offset(0, labelHeight + _gap));
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _inset +
        (_label?.getMinIntrinsicWidth(double.infinity) ?? 0) +
        _besideAction((action) => action.getMinIntrinsicWidth(double.infinity)),
    _body?.getMinIntrinsicWidth(double.infinity) ?? 0,
  );

  @override
  double computeMaxIntrinsicWidth(double height) => math.max(
    _inset +
        (_label?.getMaxIntrinsicWidth(double.infinity) ?? 0) +
        _besideAction((action) => action.getMaxIntrinsicWidth(double.infinity)),
    _body?.getMaxIntrinsicWidth(double.infinity) ?? 0,
  );

  double _intrinsicHeight(double width) {
    final labelWidth = math.max(
      0.0,
      width -
          _inset -
          _besideAction(
            (action) => action.getMaxIntrinsicWidth(double.infinity),
          ),
    );
    return (_label?.getMinIntrinsicHeight(labelWidth) ?? 0) +
        _gap +
        (_body?.getMinIntrinsicHeight(width) ?? 0);
  }

  @override
  double computeMinIntrinsicHeight(double width) => _intrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _intrinsicHeight(width);

  @override
  Rect get paintBounds => switch (_actionRect) {
    final Rect action => (Offset.zero & size).expandToInclude(action),
    null => Offset.zero & size,
  };

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in [_label, _body, _action]) {
      if (child != null) context.paintChild(child, offset + _offsetOf(child));
    }
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final reach = _actionRect;
    if (!size.contains(position) && !(reach?.contains(position) ?? false)) {
      return false;
    }
    if (hitTestChildren(result, position: position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }

  /// The body first: where the action overhangs it, the body keeps its taps.
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [_body, _action, _label]) {
      if (child == null) continue;
      final hit = result.addWithPaintOffset(
        offset: _offsetOf(child),
        position: position,
        hitTest: (result, transformed) =>
            child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }
}
