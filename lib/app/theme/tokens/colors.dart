import 'package:material_ui/material_ui.dart';

/// Semantic colour roles. Surfaces are separated by tone only — the design
/// system has no borders and no shadows.
@immutable
final class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.background,
    required this.surface,
    required this.surfaceRaised,
    required this.surfaceSunken,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentText,
    required this.onAccent,
    required this.danger,
    required this.warning,
    required this.success,
    required this.emphasis,
    required this.info,
    required this.scrim,
  });

  static const AppColors dark = AppColors(
    background: Color(0xFF0E0E11),
    surface: Color(0xFF17171B),
    surfaceRaised: Color(0xFF202026),
    surfaceSunken: Color(0xFF0A0A0C),
    textPrimary: Color(0xFFF2F2F4),
    textSecondary: Color(0xFFA0A0A8),
    textMuted: Color(0xFF868691),
    accent: Color(0xFFF5F5F5),
    accentText: Color(0xFFF5F5F5),
    onAccent: Color(0xFF141417),
    danger: Color(0xFFFF5A5A),
    warning: Color(0xFFF5A524),
    success: Color(0xFF3FD68A),
    emphasis: Color(0xFFA88BFA),
    info: Color(0xFF5AA9F5),
    scrim: Color(0x99000000),
  );

  /// On OLED a black pixel is unlit, the surfaces carry the separation.
  static const AppColors oled = AppColors(
    background: Color(0xFF000000),
    surface: Color(0xFF0D0D10),
    surfaceRaised: Color(0xFF1A1A1F),
    surfaceSunken: Color(0xFF000000),
    textPrimary: Color(0xFFF2F2F4),
    textSecondary: Color(0xFFA0A0A8),
    textMuted: Color(0xFF868691),
    accent: Color(0xFFF5F5F5),
    accentText: Color(0xFFF5F5F5),
    onAccent: Color(0xFF141417),
    danger: Color(0xFFFF5A5A),
    warning: Color(0xFFF5A524),
    success: Color(0xFF3FD68A),
    emphasis: Color(0xFFA88BFA),
    info: Color(0xFF5AA9F5),
    scrim: Color(0xCC000000),
  );

  static const AppColors light = AppColors(
    background: Color(0xFFFAFAFA),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFF2F2F4),
    surfaceSunken: Color(0xFFEFEFF1),
    textPrimary: Color(0xFF141417),
    textSecondary: Color(0xFF5C5C66),
    textMuted: Color(0xFF6C6C76),
    accent: Color(0xFF1F1F1F),
    accentText: Color(0xFF1F1F1F),
    onAccent: Color(0xFFF2F2F4),
    danger: Color(0xFFD22727),
    warning: Color(0xFF9D5E00),
    success: Color(0xFF117D4A),
    emphasis: Color(0xFF6D3FD6),
    info: Color(0xFF1F63C9),
    scrim: Color(0x66000000),
  );

  final Color background;
  final Color surface;
  final Color surfaceRaised;
  final Color surfaceSunken;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;

  /// Readable against a surface, unlike the possibly pale [accent] fill.
  final Color accentText;

  final Color onAccent;
  final Color danger;
  final Color warning;
  final Color success;

  /// Not the accent, which is the user's choice and could change the meaning.
  final Color emphasis;

  /// Not the accent, which is neutral until picked.
  final Color info;

  final Color scrim;

  bool get isDark => background.computeLuminance() < 0.5;

  /// A field or a well set into a raised surface: the step furthest from the
  /// text, since the light palette's sunken tone sits next to its raised one.
  Color get inset => isDark ? surfaceSunken : surface;

  /// A chosen option on a raised surface: a step lighter, as it is on a card.
  Color get raisedLift => isDark
      ? Color.alphaBlend(textPrimary.withValues(alpha: 0.07), surfaceRaised)
      : surface;

  /// [color] as it shows over the bare background: a glass surface is
  /// translucent, and what must hide what lies under it cannot be.
  Color solid(Color color) => Color.alphaBlend(color, background);

  /// How much of a tone [wash] lays over [surface]: little enough for
  /// `textSecondary` to keep 4.5:1 on it.
  static const double washShare = 0.10;

  /// How much of a tone [flood] lays over [surface]: what a hold has filled.
  static const double floodShare = 0.55;

  /// How much a pointer resting on a surface lifts its tone.
  static const double hoverShare = 0.04;

  Color get hover => textPrimary.withValues(alpha: hoverShare);

  /// A block tinted by [tone], for what asks for attention without a rim.
  Color wash(Color tone) =>
      Color.alphaBlend(tone.withValues(alpha: washShare), surface);

  /// The denser step of [wash], still carrying `textPrimary`.
  Color flood(Color tone) =>
      Color.alphaBlend(tone.withValues(alpha: floodShare), surface);

  @override
  AppColors copyWith({
    Color? background,
    Color? surface,
    Color? surfaceRaised,
    Color? surfaceSunken,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentText,
    Color? onAccent,
    Color? danger,
    Color? warning,
    Color? success,
    Color? emphasis,
    Color? info,
    Color? scrim,
  }) => AppColors(
    background: background ?? this.background,
    surface: surface ?? this.surface,
    surfaceRaised: surfaceRaised ?? this.surfaceRaised,
    surfaceSunken: surfaceSunken ?? this.surfaceSunken,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    textMuted: textMuted ?? this.textMuted,
    accent: accent ?? this.accent,
    accentText: accentText ?? this.accentText,
    onAccent: onAccent ?? this.onAccent,
    danger: danger ?? this.danger,
    warning: warning ?? this.warning,
    success: success ?? this.success,
    emphasis: emphasis ?? this.emphasis,
    info: info ?? this.info,
    scrim: scrim ?? this.scrim,
  );

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    return AppColors(
      background: Color.lerp(background, other.background, t) ?? background,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      surfaceRaised:
          Color.lerp(surfaceRaised, other.surfaceRaised, t) ?? surfaceRaised,
      surfaceSunken:
          Color.lerp(surfaceSunken, other.surfaceSunken, t) ?? surfaceSunken,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary:
          Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      textMuted: Color.lerp(textMuted, other.textMuted, t) ?? textMuted,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      accentText: Color.lerp(accentText, other.accentText, t) ?? accentText,
      onAccent: Color.lerp(onAccent, other.onAccent, t) ?? onAccent,
      danger: Color.lerp(danger, other.danger, t) ?? danger,
      warning: Color.lerp(warning, other.warning, t) ?? warning,
      success: Color.lerp(success, other.success, t) ?? success,
      emphasis: Color.lerp(emphasis, other.emphasis, t) ?? emphasis,
      info: Color.lerp(info, other.info, t) ?? info,
      scrim: Color.lerp(scrim, other.scrim, t) ?? scrim,
    );
  }
}
