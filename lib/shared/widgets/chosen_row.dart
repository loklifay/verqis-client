import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import 'raised_ground.dart';

/// The chosen row: a surface a step above what it stands on and an accent bar
/// at its start, the page's ink kept.
class ChosenRow extends StatelessWidget {
  const ChosenRow({
    required this.on,
    required this.child,
    this.compact = false,
    this.ground,
    super.key,
  });

  final bool on;
  final bool compact;
  final Widget child;

  /// Null takes `surface`, a step above the page.
  final Color? ground;

  static RRect barOf(
    Rect row, {
    required AppSpacing spacing,
    required AppRadii radii,
    required TextDirection textDirection,
  }) {
    final width = spacing.xs - 1;
    final left = switch (textDirection) {
      TextDirection.ltr => row.left,
      TextDirection.rtl => row.right - width,
    };
    return RRect.fromRectAndRadius(
      Rect.fromLTWH(
        left,
        row.top + spacing.md,
        width,
        row.height - 2 * spacing.md,
      ),
      Radius.circular(radii.pill),
    );
  }

  /// Paints [barOf] in [color] on whatever it is the foreground of.
  static CustomPainter barPainter(BuildContext context, Color color) =>
      _BarPainter(
        color: color,
        spacing: context.spacing,
        radii: context.radii,
        textDirection: Directionality.of(context),
      );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final motion = context.motion;
    final radius = compact ? context.radii.smAll : context.radii.mdAll;
    final fill =
        ground ??
        (RaisedGround.of(context) ? colors.raisedLift : colors.surface);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: on ? 1 : 0),
      duration: motion.select,
      curve: motion.standard,
      child: child,
      builder: (context, shown, child) => DecoratedBox(
        decoration: BoxDecoration(
          color: fill.withValues(alpha: fill.a * shown),
          borderRadius: radius,
        ),
        child: CustomPaint(
          foregroundPainter: shown > 0
              ? barPainter(
                  context,
                  colors.accent.withValues(alpha: colors.accent.a * shown),
                )
              : null,
          child: child,
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  const _BarPainter({
    required this.color,
    required this.spacing,
    required this.radii,
    required this.textDirection,
  });

  final Color color;
  final AppSpacing spacing;
  final AppRadii radii;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    ChosenRow.barOf(
      Offset.zero & size,
      spacing: spacing,
      radii: radii,
      textDirection: textDirection,
    ),
    Paint()..color = color,
  );

  @override
  bool shouldRepaint(_BarPainter oldDelegate) =>
      color != oldDelegate.color ||
      spacing != oldDelegate.spacing ||
      radii != oldDelegate.radii ||
      textDirection != oldDelegate.textDirection;
}
