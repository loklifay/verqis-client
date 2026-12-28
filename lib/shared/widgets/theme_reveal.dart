import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import '../../app/theme/tokens/tokens.dart';

/// Plays a theme change as a circle of the new theme spreading from what asked
/// for it, over a picture of the old one.
class ThemeRevealHost extends StatefulWidget {
  const ThemeRevealHost({
    required this.onRevealing,
    required this.child,
    super.key,
  });

  /// True for the length of a reveal: the app's own theme animation has to
  /// stand still meanwhile, or the circle would open on a half-faded theme.
  final ValueChanged<bool> onRevealing;

  final Widget child;

  /// Without a host, or with motion reduced, [change] simply runs.
  static void run(BuildContext context, VoidCallback change) {
    final host = context.findAncestorStateOfType<_ThemeRevealHostState>();
    final box = context.findRenderObject();
    final duration = context.motion.reveal;
    if (host == null ||
        duration == Duration.zero ||
        box is! RenderBox ||
        !box.hasSize) {
      change();
      return;
    }
    host._reveal(
      from: box.localToGlobal(box.size.center(Offset.zero)),
      duration: duration,
      change: change,
    );
  }

  @override
  State<ThemeRevealHost> createState() => _ThemeRevealHostState();
}

class _ThemeRevealHostState extends State<ThemeRevealHost>
    with SingleTickerProviderStateMixin {
  final GlobalKey _boundary = GlobalKey();
  late final AnimationController _progress = AnimationController(vsync: this)
    ..addStatusListener(_onStatus);
  ui.Image? _before;
  Offset _origin = Offset.zero;

  @override
  void dispose() {
    _progress.dispose();
    _before?.dispose();
    super.dispose();
  }

  void _reveal({
    required Offset from,
    required Duration duration,
    required VoidCallback change,
  }) {
    final boundary = _boundary.currentContext?.findRenderObject();
    final host = context.findRenderObject();
    var stale = false;
    assert(() {
      stale = boundary is RenderRepaintBoundary && boundary.debugNeedsPaint;
      return true;
    }());
    if (boundary is! RenderRepaintBoundary || host is! RenderBox || stale) {
      change();
      return;
    }

    final before = boundary.toImageSync(
      pixelRatio: View.of(context).devicePixelRatio,
    );
    _before?.dispose();
    setState(() {
      _before = before;
      _origin = host.globalToLocal(from);
    });
    widget.onRevealing(true);
    change();
    _progress
      ..duration = duration
      ..forward(from: 0);
  }

  void _onStatus(AnimationStatus status) {
    if (!status.isCompleted) return;
    _before?.dispose();
    setState(() => _before = null);
    widget.onRevealing(false);
  }

  @override
  Widget build(BuildContext context) {
    final before = _before;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        RepaintBoundary(key: _boundary, child: widget.child),
        if (before != null)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _RevealPainter(
                  before: before,
                  origin: _origin,
                  progress: _progress,
                  curve: context.motion.standard,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _RevealPainter extends CustomPainter {
  _RevealPainter({
    required this.before,
    required this.origin,
    required this.progress,
    required this.curve,
  }) : super(repaint: progress);

  final ui.Image before;
  final Offset origin;
  final Animation<double> progress;
  final Curve curve;

  @override
  void paint(Canvas canvas, Size size) {
    final reach = [
      Offset.zero,
      size.topRight(Offset.zero),
      size.bottomLeft(Offset.zero),
      size.bottomRight(Offset.zero),
    ].map((corner) => (corner - origin).distance).reduce(math.max);
    final bounds = Offset.zero & size;
    canvas
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(bounds)
          ..addOval(
            Rect.fromCircle(
              center: origin,
              radius: reach * curve.transform(progress.value),
            ),
          ),
      )
      ..drawImageRect(
        before,
        Offset.zero & Size(before.width.toDouble(), before.height.toDouble()),
        bounds,
        Paint()..filterQuality = FilterQuality.low,
      );
  }

  @override
  bool shouldRepaint(_RevealPainter oldDelegate) =>
      oldDelegate.before != before ||
      oldDelegate.origin != origin ||
      oldDelegate.progress != progress ||
      oldDelegate.curve != curve;
}
