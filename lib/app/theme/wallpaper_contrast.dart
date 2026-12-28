import 'package:material_ui/material_ui.dart';

import 'accent.dart';

/// How much of [background] to lay under [text] so that it reads at [minimum]
/// under the theme's own [fadePercent], whatever the picture: the all white
/// and the all black one decide.
double wallpaperBackingOpacity({
  required Color background,
  required Color text,
  required int fadePercent,
  double minimum = minimumAccentContrast,
}) {
  final fade = (fadePercent / 100).clamp(0.0, 1.0);
  bool reads(double backing) {
    for (final picture in const [Color(0xFFFFFFFF), Color(0xFF000000)]) {
      final faded = Color.alphaBlend(
        background.withValues(alpha: fade),
        picture,
      );
      final shown = Color.alphaBlend(
        background.withValues(alpha: backing),
        faded,
      );
      if (contrastRatio(text, shown) < minimum) return false;
    }
    return true;
  }

  const steps = 20;
  for (var step = 0; step <= steps; step++) {
    if (reads(step / steps)) return step / steps;
  }
  return 1;
}
