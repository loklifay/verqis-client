import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Lays its child out wider by [extent] on both sides than the room it takes,
/// so the child overhangs the padding around it. Taps on the overhang reach
/// it only where the ancestors span it too.
class AppBleed extends SingleChildRenderObjectWidget {
  const AppBleed({required this.extent, required super.child, super.key});

  final double extent;

  @override
  RenderAppBleed createRenderObject(BuildContext context) =>
      RenderAppBleed(extent);

  @override
  void updateRenderObject(BuildContext context, RenderAppBleed renderObject) =>
      renderObject.extent = extent;
}

class RenderAppBleed extends RenderShiftedBox {
  RenderAppBleed(this._extent) : super(null);

  double _extent;
  set extent(double value) {
    if (value == _extent) return;
    _extent = value;
    markNeedsLayout();
  }

  /// None where the width is unbounded: there is no edge to reach.
  double _bleedFor(BoxConstraints constraints) =>
      constraints.hasBoundedWidth ? _extent : 0;

  BoxConstraints _childConstraints(BoxConstraints constraints) {
    final bleed = _bleedFor(constraints);
    return constraints.copyWith(
      minWidth: constraints.minWidth + 2 * bleed,
      maxWidth: constraints.maxWidth + 2 * bleed,
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      math.max(0, (child?.getMinIntrinsicWidth(height) ?? 0) - 2 * _extent);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      math.max(0, (child?.getMaxIntrinsicWidth(height) ?? 0) - 2 * _extent);

  @override
  double computeMinIntrinsicHeight(double width) =>
      child?.getMinIntrinsicHeight(width + 2 * _extent) ?? 0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      child?.getMaxIntrinsicHeight(width + 2 * _extent) ?? 0;

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    final inner = child.getDryLayout(_childConstraints(constraints));
    final bleed = _bleedFor(constraints);
    return constraints.constrain(Size(inner.width - 2 * bleed, inner.height));
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    final bleed = _bleedFor(constraints);
    child.layout(_childConstraints(constraints), parentUsesSize: true);
    if (child.parentData case final BoxParentData data) {
      data.offset = Offset(-bleed, 0);
    }
    size = constraints.constrain(
      Size(child.size.width - 2 * bleed, child.size.height),
    );
  }
}
