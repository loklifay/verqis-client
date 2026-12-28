import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../domain/settings/modal_look.dart';

/// How far a glass pane blurs what lies behind it, in logical pixels.
double glassSigmaOf(GlassBlur blur) => switch (blur) {
  GlassBlur.light => 6,
  GlassBlur.medium => 14,
  GlassBlur.strong => 24,
};

/// A pane cut to [borderRadius] that blurs what lies behind it by [sigma]
/// under [color]. Without a [sigma] it is the fill alone. The [border] is drawn
/// over the content, so a child with its own ground does not cover it.
class AppGlass extends StatelessWidget {
  const AppGlass({
    required this.borderRadius,
    required this.child,
    this.sigma,
    this.color,
    this.border,
    super.key,
  });

  final BorderRadiusGeometry borderRadius;
  final Widget child;
  final double? sigma;
  final Color? color;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    var body = child;
    if (color case final Color color) {
      body = DecoratedBox(
        decoration: BoxDecoration(color: color),
        child: body,
      );
    }
    if (border case final BoxBorder border) {
      body = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(border: border, borderRadius: borderRadius),
        child: body,
      );
    }
    return ClipRRect(
      borderRadius: borderRadius,
      child: switch (sigma) {
        final double sigma => BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: body,
        ),
        null => body,
      },
    );
  }
}
