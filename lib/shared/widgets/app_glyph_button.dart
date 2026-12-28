import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../icons/app_icons.dart';
import 'focus_ring.dart';

/// An icon with no ground of its own: hover and press brighten the glyph and
/// light a glow around it. Focus from a keyboard or a remote keeps the disc,
/// which reads across a room.
class AppGlyphButton extends StatefulWidget {
  const AppGlyphButton({
    required this.icon,
    required this.color,
    required this.onPressed,
    required this.tooltip,
    this.size = AppIconSize.md,
    this.extent = kMinInteractiveDimension,
    this.semanticLabel,
    super.key,
  });

  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;

  /// Null where something around names the button, or no overlay is there to
  /// hold a tooltip.
  final String? tooltip;

  final double size;

  /// The side of the square that takes the press.
  final double extent;

  final String? semanticLabel;

  @override
  State<AppGlyphButton> createState() => _AppGlyphButtonState();
}

class _AppGlyphButtonState extends State<AppGlyphButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final motion = context.motion;
    final enabled = widget.onPressed != null;
    final lit = enabled && (_hovered || _pressed);
    final bright = _brighten(widget.color, dark: colors.isDark);

    final button = FocusRing(
      circle: true,
      child: InkResponse(
        onTap: widget.onPressed,
        onHover: (hovered) => setState(() => _hovered = hovered),
        onHighlightChanged: (pressed) => setState(() => _pressed = pressed),
        radius: widget.extent / 2,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        child: SizedBox.square(
          dimension: widget.extent,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: lit ? (_pressed ? 1 : 0.7) : 0),
            duration: motion.listItem,
            curve: motion.standard,
            builder: (context, glow, _) {
              final color = Color.lerp(widget.color, bright, glow);
              return Icon(
                widget.icon,
                size: widget.size,
                color: color,
                semanticLabel: widget.semanticLabel,
                shadows: [
                  if (glow > 0)
                    Shadow(
                      color: bright.withValues(alpha: 0.6 * glow),
                      blurRadius: widget.size * 0.5 * glow,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
    return switch (widget.tooltip) {
      final String message => Tooltip(message: message, child: button),
      null => button,
    };
  }
}

/// Toward more contrast with the page: lighter on a dark theme, deeper on a
/// light one.
Color _brighten(Color color, {required bool dark}) {
  final hsl = HSLColor.fromColor(color);
  final lightness = dark
      ? hsl.lightness + (1 - hsl.lightness) * 0.5
      : hsl.lightness * 0.7;
  return hsl
      .withLightness(lightness.clamp(0, 1))
      .withSaturation((hsl.saturation * 1.15).clamp(0, 1))
      .toColor();
}
