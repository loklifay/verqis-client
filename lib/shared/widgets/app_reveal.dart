import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';

/// A null child folds the block away while the last child stays until the fold
/// ends. Not `AnimatedSize`, which breaks at reduced motion's zero duration.
class AppReveal extends StatefulWidget {
  const AppReveal({required this.child, super.key});

  final Widget? child;

  @override
  State<AppReveal> createState() => _AppRevealState();
}

class _AppRevealState extends State<AppReveal> {
  Widget? _folding;

  @override
  void initState() {
    super.initState();
    _folding = widget.child;
  }

  @override
  void didUpdateWidget(AppReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    _folding = widget.child ?? _folding;
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final child = _folding;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: widget.child == null ? 0 : 1),
      duration: motion.connect,
      curve: motion.standard,
      builder: (context, extent, _) => extent == 0 || child == null
          ? const SizedBox.shrink()
          : ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: extent,
                child: Opacity(opacity: extent, child: child),
              ),
            ),
    );
  }
}

/// [AppReveal] for a sliver, so a long list folds while still built lazily.
class AppSliverReveal extends StatefulWidget {
  const AppSliverReveal({required this.sliver, super.key});

  final Widget? sliver;

  @override
  State<AppSliverReveal> createState() => _AppSliverRevealState();
}

class _AppSliverRevealState extends State<AppSliverReveal> {
  Widget? _folding;

  @override
  void initState() {
    super.initState();
    _folding = widget.sliver;
  }

  @override
  void didUpdateWidget(AppSliverReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    _folding = widget.sliver ?? _folding;
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final sliver = _folding;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: widget.sliver == null ? 0 : 1),
      duration: motion.connect,
      curve: motion.standard,
      builder: (context, extent, _) => extent == 0 || sliver == null
          ? const SliverToBoxAdapter()
          : _SliverFold(
              extent: extent,
              sliver: SliverOpacity(opacity: extent, sliver: sliver),
            ),
    );
  }
}

class _SliverFold extends SingleChildRenderObjectWidget {
  const _SliverFold({required this.extent, required Widget sliver})
    : super(child: sliver);

  final double extent;

  @override
  _RenderSliverFold createRenderObject(BuildContext context) =>
      _RenderSliverFold(extent);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSliverFold renderObject,
  ) {
    renderObject.extent = extent;
  }
}

/// Lays the child out whole and claims [extent] of its scroll extent, so what
/// follows moves up with the fold.
class _RenderSliverFold extends RenderProxySliver {
  _RenderSliverFold(this._extent);

  double _extent;
  set extent(double value) {
    if (value == _extent) return;
    _extent = value;
    markNeedsLayout();
  }

  final LayerHandle<ClipRectLayer> _clip = LayerHandle<ClipRectLayer>();

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      geometry = SliverGeometry.zero;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    final whole = child.geometry ?? SliverGeometry.zero;
    if (whole.scrollOffsetCorrection != null) {
      geometry = whole;
      return;
    }
    final scrollExtent = whole.scrollExtent * _extent;
    final paintExtent = math.min(
      whole.paintExtent,
      calculatePaintOffset(constraints, from: 0, to: scrollExtent),
    );
    final layoutExtent = math.min(whole.layoutExtent, paintExtent);
    geometry = SliverGeometry(
      scrollExtent: scrollExtent,
      paintExtent: paintExtent,
      layoutExtent: layoutExtent,
      cacheExtent: math.max(
        layoutExtent,
        math.min(
          whole.cacheExtent,
          calculateCacheOffset(constraints, from: 0, to: scrollExtent),
        ),
      ),
      maxPaintExtent: math.max(paintExtent, whole.maxPaintExtent * _extent),
      hitTestExtent: paintExtent,
      hasVisualOverflow:
          whole.hasVisualOverflow || paintExtent < whole.paintExtent,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || !(geometry?.visible ?? false)) {
      _clip.layer = null;
      return;
    }
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & getAbsoluteSize(),
      super.paint,
      oldLayer: _clip.layer,
    );
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}
