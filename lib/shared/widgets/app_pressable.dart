import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import 'focus_ring.dart';

/// How a surface answers a press: the content giving way a little, a pointer
/// resting on it or pressing it lifting its tone, and [FocusRing] for a
/// keyboard or a remote. Activation and semantics are those of an `InkWell`.
class AppPressable extends StatefulWidget {
  const AppPressable({
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.borderRadius,
    this.color,
    this.focusNode,
    this.autofocus = false,
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// The surface's own corners, [AppRadii.md] when null.
  final BorderRadius? borderRadius;

  /// The surface's own ground, given way with the content. None when the
  /// surface under it is already painted.
  final Color? color;

  final FocusNode? focusNode;
  final bool autofocus;

  /// What the content shrinks to while pressed.
  static const double pressedScale = 0.98;

  @override
  State<AppPressable> createState() => _AppPressableState();
}

class _AppPressableState extends State<AppPressable> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  void didUpdateWidget(AppPressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onTap == null && widget.onLongPress == null) {
      _hovered = false;
      _pressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final motion = context.motion;
    final radius = widget.borderRadius ?? context.radii.mdAll;

    final ground = widget.color;
    return FocusRing(
      borderRadius: radius,
      child: AnimatedScale(
        scale: _pressed ? AppPressable.pressedScale : 1,
        duration: motion.press,
        curve: motion.standard,
        child: Material(
          type: ground == null
              ? MaterialType.transparency
              : MaterialType.canvas,
          color: ground,
          borderRadius: radius,
          clipBehavior: ground == null ? Clip.none : Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            borderRadius: radius,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            onHover: (hovered) => setState(() => _hovered = hovered),
            onHighlightChanged: (pressed) => setState(() => _pressed = pressed),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                color: _hovered || _pressed ? colors.hover : null,
                borderRadius: radius,
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
