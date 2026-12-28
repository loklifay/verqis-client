import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'accent.dart';
import 'app_themes.dart';
import 'tokens/tokens.dart';

/// Below this a spot of a photo is grey, and its themes stay neutral.
const double _neutralSaturation = 0.1;

/// The spread of the channels under which a spot is grey whatever its HSL
/// saturation says, which reaches 1 for a pixel near black or near white. A
/// navy or a pastel spreads well past it, a noisy grey well under.
const double _neutralChroma = 0.05;

/// How far a surface moves towards the spot's colour.
const double _surfaceTint = 0.08;

/// The light and the dark theme [sample] suggests: its hue is the accent, and
/// the surfaces lean towards it as far as every role still reads.
({AppColors light, AppColors dark}) photoThemes(Color sample) => (
  light: _palette(sample, AppColors.light),
  dark: _palette(sample, AppColors.dark),
);

/// [base] in the colour of [sample]: the accent from its hue and the surfaces
/// leaning to it, with the ink and the state colours moved in lightness only as
/// far as their contrast rule needs, so the hue of each survives.
AppColors _palette(Color sample, AppColors base) {
  final spot = HSLColor.fromColor(sample);
  if (spot.saturation < _neutralSaturation ||
      _chromaOf(sample) < _neutralChroma) {
    return base;
  }
  final accent = AccentSettings(hue: spot.hue, saturation: spot.saturation);
  final tone = HSLColor.fromAHSL(1, spot.hue, spot.saturation, 0.5).toColor();
  var colors = base;
  for (final role in _surfaces) {
    final surface = Color.lerp(role.of(base), tone, _surfaceTint);
    if (surface != null) colors = role.apply(colors, surface);
  }
  final resolved = resolveAccent(accent, colors);
  colors = colors.copyWith(
    accent: resolved.fill,
    accentText: resolved.text,
    onAccent: resolved.onFill,
  );
  for (final role in ThemeRole.values) {
    final rule = role.contrast;
    if (rule == null || _resolvedWithAccent.contains(role)) continue;
    colors = role.apply(
      colors,
      _readable(
        role.of(colors),
        against: [for (final surface in rule.against) surface.of(colors)],
        minimum: rule.minimum,
        isDark: colors.isDark,
      ),
    );
  }
  return colors;
}

const List<ThemeRole> _surfaces = [
  ThemeRole.background,
  ThemeRole.surface,
  ThemeRole.surfaceRaised,
  ThemeRole.surfaceSunken,
];

const Set<ThemeRole> _resolvedWithAccent = {
  ThemeRole.accent,
  ThemeRole.onAccent,
  ThemeRole.accentText,
};

/// [color] with only its lightness moved away from the surfaces until it
/// reads on all of them, black or white when the hue cannot.
Color _readable(
  Color color, {
  required List<Color> against,
  required double minimum,
  required bool isDark,
}) {
  bool reads(Color candidate) =>
      against.every((surface) => contrastRatio(candidate, surface) >= minimum);
  if (reads(color)) return color;
  final hsl = HSLColor.fromColor(color);
  final step = isDark ? 0.01 : -0.01;
  var lightness = hsl.lightness;
  for (var attempt = 0; attempt < 100; attempt++) {
    lightness = (lightness + step).clamp(0.0, 1.0);
    final candidate = hsl.withLightness(lightness).toColor();
    if (reads(candidate)) return candidate;
  }
  return isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
}

double _chromaOf(Color color) =>
    math.max(color.r, math.max(color.g, color.b)) -
    math.min(color.r, math.min(color.g, color.b));

/// Whether every role keeps the contrast its rule asks.
bool readsEverywhere(AppColors colors) => ThemeRole.values.every((role) {
  final rule = role.contrast;
  final weakest = role.weakestIn(colors);
  return rule == null || weakest == null || weakest.ratio >= rule.minimum;
});
