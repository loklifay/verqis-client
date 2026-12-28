import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'tokens/tokens.dart';

const double minimumAccentContrast = 4.5;

/// A fill need only stand apart from the surface behind it.
const double minimumAccentFillContrast = 3;

/// No lightness: it is derived from the theme, or a dark accent could land on
/// a dark background.
@immutable
final class AccentSettings {
  const AccentSettings({required this.hue, required this.saturation});

  static const AccentSettings neutral = AccentSettings(hue: 0, saturation: 0);

  final double hue;
  final double saturation;

  bool get isNeutral => saturation == 0;

  /// Equal within the rounding of a pair read back from a stored colour.
  bool resembles(AccentSettings other) {
    const saturationStep = 0.02;
    if ((saturation - other.saturation).abs() >= saturationStep) return false;
    if (saturation < saturationStep) return true;
    final apart = (hue - other.hue).abs() % 360;
    return math.min(apart, 360 - apart) < 2;
  }

  AccentSettings copyWith({double? hue, double? saturation}) => AccentSettings(
    hue: hue ?? this.hue,
    saturation: saturation ?? this.saturation,
  );

  @override
  bool operator ==(Object other) =>
      other is AccentSettings &&
      other.hue == hue &&
      other.saturation == saturation;

  @override
  int get hashCode => Object.hash(hue, saturation);
}

enum AccentPreset {
  neutral(AccentSettings.neutral),
  blue(AccentSettings(hue: 210, saturation: 0.55)),
  violet(AccentSettings(hue: 265, saturation: 0.55)),
  green(AccentSettings(hue: 150, saturation: 0.55)),
  orange(AccentSettings(hue: 30, saturation: 0.55)),
  pink(AccentSettings(hue: 330, saturation: 0.55));

  const AccentPreset(this.settings);

  final AccentSettings settings;
}

double contrastRatio(Color first, Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  final (higher, lower) = a > b ? (a, b) : (b, a);
  return (higher + 0.05) / (lower + 0.05);
}

/// Split so the light theme's fill can be pale while its text stays dark.
@immutable
final class ResolvedAccent {
  const ResolvedAccent({
    required this.fill,
    required this.onFill,
    required this.text,
  });

  final Color fill;
  final Color onFill;
  final Color text;
}

ResolvedAccent resolveAccent(AccentSettings accent, AppColors palette) {
  final fill = accentFill(accent, palette);
  return ResolvedAccent(
    fill: fill,
    onFill: accentForeground(fill),
    text: _accentText(accent, palette),
  );
}

/// Lightness follows saturation. A fill where neither ink clears 4.5:1 (full
/// violet) is moved out of that band.
Color accentFill(AccentSettings accent, AppColors palette) {
  final isDark = palette.isDark;
  return _towardsExtreme(
    accent: accent,
    lightness: _startingLightness(accent, isDark: isDark),
    isDark: isDark,
    accepts: (candidate) =>
        contrastRatio(candidate, palette.background) >=
            minimumAccentFillContrast &&
        contrastRatio(candidate, accentForeground(candidate)) >=
            minimumAccentContrast,
  );
}

double _startingLightness(AccentSettings accent, {required bool isDark}) =>
    isDark
    ? 0.96 - 0.34 * accent.saturation
    : 0.12 + 0.70 * math.pow(accent.saturation, 0.7);

/// Depends on the fill, not the theme.
Color accentForeground(Color fill) =>
    contrastRatio(fill, AppColors.light.textPrimary) >=
        contrastRatio(fill, AppColors.dark.textPrimary)
    ? AppColors.light.textPrimary
    : AppColors.dark.textPrimary;

/// Every surface a component puts text on: the page, its cards and panels,
/// and the fields.
List<Color> textSurfacesOf(AppColors palette) => [
  palette.background,
  palette.surface,
  palette.surfaceRaised,
  palette.surfaceSunken,
];

Color _accentText(AccentSettings accent, AppColors palette) {
  final isDark = palette.isDark;
  final surfaces = textSurfacesOf(palette);
  return _towardsExtreme(
    accent: accent,
    lightness: _startingLightness(accent, isDark: isDark),
    isDark: isDark,
    accepts: (candidate) => surfaces.every(
      (surface) => contrastRatio(candidate, surface) >= minimumAccentContrast,
    ),
  );
}

/// Only lightness gives way, so the hue survives.
Color _towardsExtreme({
  required AccentSettings accent,
  required double lightness,
  required bool isDark,
  required bool Function(Color candidate) accepts,
}) {
  var value = lightness;
  final step = isDark ? 0.01 : -0.01;
  for (var attempt = 0; attempt <= 100; attempt++) {
    final candidate = HSLColor.fromAHSL(
      1,
      accent.hue,
      accent.saturation,
      value.clamp(0.0, 1.0),
    ).toColor();
    if (accepts(candidate)) return candidate;
    value += step;
  }
  return isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
}

String formatAccentHex(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

@immutable
final class AccentHexParse {
  const AccentHexParse({required this.accent, required this.lightnessAdjusted});

  final AccentSettings accent;
  final bool lightnessAdjusted;
}

final RegExp _hexPattern = RegExp(r'^#?([0-9A-Fa-f]{6})$');

/// Six hex digits with at most one leading `#`, null for anything else.
Color? parseHexColor(String input) {
  final digits = _hexPattern.firstMatch(input.trim())?.group(1);
  return digits == null
      ? null
      : Color(0xFF000000 | int.parse(digits, radix: 16));
}

/// Returns null when the input is not a six-digit hex colour.
AccentHexParse? parseAccentHex(String input, AppColors palette) {
  final color = parseHexColor(input);
  if (color == null) return null;
  final entered = HSLColor.fromColor(color);
  final accent = AccentSettings(
    hue: entered.hue,
    saturation: entered.saturation,
  );
  final resolved = HSLColor.fromColor(accentFill(accent, palette));
  return AccentHexParse(
    accent: accent,
    lightnessAdjusted: (resolved.lightness - entered.lightness).abs() > 0.02,
  );
}
