import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/glass_look.dart';
import 'app_surface.dart';

/// The edge is the difference between the outer and inner rounded shapes, so it
/// follows the rounding. A backdrop under the surface would leak colour through
/// the antialiased inner corners.
class AccentEdge extends StatelessWidget {
  const AccentEdge({
    required this.color,
    required this.child,
    this.remaining,
    this.radius,
    super.key,
  });

  static const double width = 3;

  final Color color;
  final Widget child;

  /// Null takes the theme's medium corner, as a card does.
  final double? radius;

  /// How much of the edge is still lit, 1 down to 0, null keeps it lit whole.
  final Animation<double>? remaining;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final corner = radius ?? context.radii.md;
    final countdown = remaining;

    // Painted under the content, since a `Stack` here stretches the row.
    final content = Padding(
      padding: const EdgeInsetsDirectional.only(start: width),
      child: child,
    );

    return AppSurface(
      color: colors.surfaceRaised,
      borderRadius: BorderRadius.circular(corner),
      floating: true,
      part: GlassPart.toasts,
      child: Material(
        type: MaterialType.transparency,
        child: countdown == null
            ? CustomPaint(
                painter: _EdgePainter(
                  color: color,
                  radius: corner,
                  remaining: 1,
                ),
                child: content,
              )
            : AnimatedBuilder(
                animation: countdown,
                builder: (context, child) => CustomPaint(
                  painter: _EdgePainter(
                    color: color,
                    radius: corner,
                    remaining: countdown.value.clamp(0.0, 1.0),
                  ),
                  child: child,
                ),
                child: content,
              ),
      ),
    );
  }
}

class _EdgePainter extends CustomPainter {
  const _EdgePainter({
    required this.color,
    required this.radius,
    required this.remaining,
  });

  final Color color;
  final double radius;
  final double remaining;

  /// The inner shape shares the outer trailing corners, so the edge is empty on
  /// that side.
  Path _edge(Size size) => Path.combine(
    PathOperation.difference,
    Path()..addRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
    ),
    Path()..addRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTWH(
          AccentEdge.width,
          0,
          size.width - AccentEdge.width,
          size.height,
        ),
        topLeft: Radius.circular(radius - AccentEdge.width),
        bottomLeft: Radius.circular(radius - AccentEdge.width),
        topRight: Radius.circular(radius),
        bottomRight: Radius.circular(radius),
      ),
    ),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final edge = _edge(size);
    if (remaining >= 1) {
      canvas.drawPath(edge, Paint()..color = color);
      return;
    }

    canvas.drawPath(edge, Paint()..color = color.withValues(alpha: 0.25));
    canvas
      ..save()
      ..clipRect(Rect.fromLTWH(0, 0, size.width, size.height * remaining))
      ..drawPath(edge, Paint()..color = color)
      ..restore();
  }

  @override
  bool shouldRepaint(_EdgePainter oldDelegate) =>
      color != oldDelegate.color ||
      radius != oldDelegate.radius ||
      remaining != oldDelegate.remaining;
}
