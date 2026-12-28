import 'package:material_ui/material_ui.dart';

const String appFontFamily = 'Inter';

/// Inter cannot tell `l`, `I` and `1` apart, so ligatures are off and `->` in a
/// key stays two characters.
const String _monoFontFamily = 'JetBrains Mono';

/// Inter is bundled as a single variable file, so a weight only takes effect
/// through [FontVariation] — `fontWeight` alone leaves the default instance.
@immutable
final class AppTypography extends ThemeExtension<AppTypography> {
  const AppTypography({
    required this.display,
    required this.title,
    required this.subtitle,
    required this.body,
    required this.label,
    required this.mono,
  });

  /// Letter spacing is always named, or Material 3's merges in.
  static const AppTypography standard = AppTypography(
    display: TextStyle(
      fontFamily: appFontFamily,
      fontSize: 40,
      fontWeight: FontWeight.w600,
      fontVariations: [FontVariation('wght', 600)],
      fontFeatures: [FontFeature.tabularFigures()],
      height: 1.1,
      letterSpacing: -0.5,
    ),
    title: TextStyle(
      fontFamily: appFontFamily,
      fontSize: 22,
      fontWeight: FontWeight.w600,
      fontVariations: [FontVariation('wght', 600)],
      height: 1.2,
      letterSpacing: -0.3,
    ),
    subtitle: TextStyle(
      fontFamily: appFontFamily,
      fontSize: 17,
      fontWeight: FontWeight.w500,
      fontVariations: [FontVariation('wght', 500)],
      height: 1.3,
      letterSpacing: -0.1,
    ),
    body: TextStyle(
      fontFamily: appFontFamily,
      fontSize: 15,
      fontWeight: FontWeight.w400,
      fontVariations: [FontVariation('wght', 400)],
      height: 1.45,
      letterSpacing: 0,
    ),
    label: TextStyle(
      fontFamily: appFontFamily,
      fontSize: 13,
      fontWeight: FontWeight.w500,
      fontVariations: [FontVariation('wght', 500)],
      height: 1.3,
      letterSpacing: 0,
    ),
    mono: TextStyle(
      fontFamily: _monoFontFamily,
      fontSize: 13,
      fontWeight: FontWeight.w400,
      fontFeatures: [FontFeature.disable('liga'), FontFeature.disable('calt')],
      height: 1.4,
      letterSpacing: 0,
    ),
  );

  final TextStyle display;
  final TextStyle title;
  final TextStyle subtitle;
  final TextStyle body;
  final TextStyle label;
  final TextStyle mono;

  @override
  AppTypography copyWith({
    TextStyle? display,
    TextStyle? title,
    TextStyle? subtitle,
    TextStyle? body,
    TextStyle? label,
    TextStyle? mono,
  }) => AppTypography(
    display: display ?? this.display,
    title: title ?? this.title,
    subtitle: subtitle ?? this.subtitle,
    body: body ?? this.body,
    label: label ?? this.label,
    mono: mono ?? this.mono,
  );

  /// [mono] keeps its own face, a glyph [family] lacks comes from Inter.
  AppTypography withFamily(String family) {
    TextStyle into(TextStyle style) => style.copyWith(
      fontFamily: family,
      fontFamilyFallback: const [appFontFamily],
    );
    return copyWith(
      display: into(display),
      title: into(title),
      subtitle: into(subtitle),
      body: into(body),
      label: into(label),
    );
  }

  @override
  AppTypography lerp(AppTypography? other, double t) {
    if (other == null) return this;
    return AppTypography(
      display: TextStyle.lerp(display, other.display, t) ?? display,
      title: TextStyle.lerp(title, other.title, t) ?? title,
      subtitle: TextStyle.lerp(subtitle, other.subtitle, t) ?? subtitle,
      body: TextStyle.lerp(body, other.body, t) ?? body,
      label: TextStyle.lerp(label, other.label, t) ?? label,
      mono: TextStyle.lerp(mono, other.mono, t) ?? mono,
    );
  }
}
