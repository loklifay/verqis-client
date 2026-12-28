import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../domain/settings/glass_look.dart';
import 'accent.dart';
import 'tokens/tokens.dart';

enum BuiltInTheme {
  light(AppColors.light),
  dark(AppColors.dark),
  black(AppColors.oled),
  glassLight(AppColors.light, glass: true),
  glassBlack(AppColors.oled, glass: true);

  const BuiltInTheme(this.palette, {this.glass = false});

  /// Before the accent, which is resolved against it.
  final AppColors palette;

  /// Wears the glass chosen among the skins.
  final bool glass;

  Brightness get brightness =>
      palette.isDark ? Brightness.dark : Brightness.light;

  static BuiltInTheme fallbackFor(Brightness brightness) =>
      brightness == Brightness.light ? light : dark;
}

AppColors builtInPalette(BuiltInTheme theme, AccentSettings accent) {
  final resolved = resolveAccent(accent, theme.palette);
  return theme.palette.copyWith(
    accent: resolved.fill,
    accentText: resolved.text,
    onAccent: resolved.onFill,
  );
}

enum ThemeRoleGroup { backgrounds, text, buttons, states }

/// Every colour of [AppColors] but the scrim, which follows the background.
enum ThemeRole {
  background(ThemeRoleGroup.backgrounds),
  surface(ThemeRoleGroup.backgrounds),
  surfaceRaised(ThemeRoleGroup.backgrounds),
  surfaceSunken(ThemeRoleGroup.backgrounds),
  textPrimary(ThemeRoleGroup.text),
  textSecondary(ThemeRoleGroup.text),
  textMuted(ThemeRoleGroup.text),
  accent(ThemeRoleGroup.buttons),
  onAccent(ThemeRoleGroup.buttons),
  accentText(ThemeRoleGroup.buttons),
  danger(ThemeRoleGroup.states),
  warning(ThemeRoleGroup.states),
  success(ThemeRoleGroup.states),
  info(ThemeRoleGroup.states),
  emphasis(ThemeRoleGroup.states);

  const ThemeRole(this.group);

  final ThemeRoleGroup group;

  Color of(AppColors colors) => switch (this) {
    background => colors.background,
    surface => colors.surface,
    surfaceRaised => colors.surfaceRaised,
    surfaceSunken => colors.surfaceSunken,
    textPrimary => colors.textPrimary,
    textSecondary => colors.textSecondary,
    textMuted => colors.textMuted,
    accent => colors.accent,
    onAccent => colors.onAccent,
    accentText => colors.accentText,
    danger => colors.danger,
    warning => colors.warning,
    success => colors.success,
    info => colors.info,
    emphasis => colors.emphasis,
  };

  AppColors apply(AppColors colors, Color color) => switch (this) {
    background => colors.copyWith(background: color, scrim: _scrimOver(color)),
    surface => colors.copyWith(surface: color),
    surfaceRaised => colors.copyWith(surfaceRaised: color),
    surfaceSunken => colors.copyWith(surfaceSunken: color),
    textPrimary => colors.copyWith(textPrimary: color),
    textSecondary => colors.copyWith(textSecondary: color),
    textMuted => colors.copyWith(textMuted: color),
    accent => colors.copyWith(accent: color),
    onAccent => colors.copyWith(onAccent: color),
    accentText => colors.copyWith(accentText: color),
    danger => colors.copyWith(danger: color),
    warning => colors.copyWith(warning: color),
    success => colors.copyWith(success: color),
    info => colors.copyWith(info: color),
    emphasis => colors.copyWith(emphasis: color),
  };

  /// What the role is read against, and how far apart the two must be.
  /// Null for the surfaces, which only need to differ in tone. Text is read on
  /// every surface of [textSurfacesOf].
  ({List<ThemeRole> against, double minimum})? get contrast => switch (this) {
    background || surface || surfaceRaised || surfaceSunken => null,
    accent => (against: const [background], minimum: minimumAccentFillContrast),
    onAccent => (against: const [accent], minimum: minimumAccentContrast),
    _ => (
      against: const [background, surface, surfaceRaised, surfaceSunken],
      minimum: minimumAccentContrast,
    ),
  };

  /// The pair that reads worst, null for a role with no rule.
  ({ThemeRole against, double ratio})? weakestIn(AppColors colors) {
    final rule = contrast;
    if (rule == null) return null;
    final color = of(colors);
    ({ThemeRole against, double ratio})? weakest;
    for (final against in rule.against) {
      final ratio = contrastRatio(color, against.of(colors));
      if (weakest == null || ratio < weakest.ratio) {
        weakest = (against: against, ratio: ratio);
      }
    }
    return weakest;
  }

  /// The worst pair that fails its rule and has this role on either side, as
  /// the colour read or as what it is read against. Null when all hold.
  ({ThemeRole against, double ratio})? weakestAffectedIn(AppColors colors) {
    ({ThemeRole against, double ratio, double margin})? worst;
    for (final subject in values) {
      final rule = subject.contrast;
      if (rule == null) continue;
      for (final against in rule.against) {
        if (subject != this && against != this) continue;
        final ratio = contrastRatio(subject.of(colors), against.of(colors));
        if (ratio >= rule.minimum) continue;
        final margin = ratio / rule.minimum;
        if (worst == null || margin < worst.margin) {
          worst = (against: against, ratio: ratio, margin: margin);
        }
      }
    }
    return worst == null ? null : (against: worst.against, ratio: worst.ratio);
  }

  bool readableIn(AppColors colors) {
    final rule = contrast;
    final weakest = weakestIn(colors);
    return rule == null || weakest == null || weakest.ratio >= rule.minimum;
  }
}

Color _scrimOver(Color background) => background.computeLuminance() < 0.5
    ? AppColors.dark.scrim
    : AppColors.light.scrim;

@immutable
final class CustomTheme {
  const CustomTheme({
    required this.id,
    required this.name,
    required this.colors,
    this.glass,
  });

  /// Prefixed, so it never names a [BuiltInTheme].
  static const String idPrefix = 'custom:';

  static const int nameLimit = 40;

  final String id;
  final String name;
  final AppColors colors;

  /// Null for solid surfaces.
  final GlassLook? glass;

  Brightness get brightness =>
      colors.isDark ? Brightness.dark : Brightness.light;

  CustomTheme copyWith({String? name, AppColors? colors}) => CustomTheme(
    id: id,
    name: name ?? this.name,
    colors: colors ?? this.colors,
    glass: glass,
  );

  CustomTheme withGlass(GlassLook? glass) =>
      CustomTheme(id: id, name: name, colors: colors, glass: glass);

  @override
  bool operator ==(Object other) =>
      other is CustomTheme &&
      other.id == id &&
      other.name == name &&
      other.glass == glass &&
      ThemeRole.values.every(
        (role) => role.of(other.colors) == role.of(colors),
      );

  @override
  int get hashCode => Object.hash(
    id,
    name,
    glass,
    Object.hashAll(ThemeRole.values.map((role) => role.of(colors))),
  );
}

/// What a slot names: a [BuiltInTheme] by name or a [CustomTheme] by id.
/// Anything else, or a theme of the other brightness, falls back to the slot's
/// built-in.
AppColors resolveSlotPalette({
  required Brightness slot,
  required String chosen,
  required List<CustomTheme> custom,
  required AccentSettings accent,
}) {
  for (final theme in custom) {
    if (theme.id == chosen && theme.brightness == slot) return theme.colors;
  }
  final builtIn = BuiltInTheme.values.firstWhere(
    (theme) => theme.name == chosen && theme.brightness == slot,
    orElse: () => BuiltInTheme.fallbackFor(slot),
  );
  return builtInPalette(builtIn, accent);
}

/// The glass a slot wears, null for solid: a custom theme's own, or the
/// skins' [shared] one on a glass built-in.
GlassLook? resolveSlotGlass({
  required Brightness slot,
  required String chosen,
  required List<CustomTheme> custom,
  required GlassLook shared,
}) {
  for (final theme in custom) {
    if (theme.id == chosen && theme.brightness == slot) return theme.glass;
  }
  final builtIn = BuiltInTheme.values.firstWhere(
    (theme) => theme.name == chosen && theme.brightness == slot,
    orElse: () => BuiltInTheme.fallbackFor(slot),
  );
  return builtIn.glass ? shared : null;
}

const String themeFileExtension = 'verqis-theme';

const String _format = 'verqis-theme';
const int _version = 2;

/// The file, the clipboard and storage share one shape, storage alone keeps
/// the id.
Map<String, Object?> themeToJson(CustomTheme theme, {bool withId = false}) => {
  'format': _format,
  'version': _version,
  if (withId) 'id': theme.id,
  'name': theme.name,
  'colors': {
    for (final role in ThemeRole.values)
      role.name: formatAccentHex(role.of(theme.colors)),
  },
  if (theme.glass case final GlassLook glass) 'glass': _glassToJson(glass),
};

Map<String, Object?> _glassToJson(GlassLook glass) => {
  'recipe': glass.recipe.name,
  'edges': [for (final part in glass.edges) part.name],
  if (glass.blur case final double blur) 'blur': blur,
  if (glass.tint case final double tint) 'tint': tint,
  if (glass.grain case final double grain) 'grain': grain,
};

/// A list of part names, a bare flag, as version 2 wrote it, is all or none.
Set<GlassPart> glassPartsFrom(Object? json) => switch (json) {
  false => const {},
  final List<Object?> names => {
    for (final part in GlassPart.values)
      if (names.contains(part.name)) part,
  },
  _ => GlassLook.allParts,
};

/// Out-of-range numbers are pulled in rather than refused: the theme opens,
/// a step off.
GlassLook? _glassFromJson(Object? json) {
  if (json is! Map<String, Object?>) return null;
  final recipe = GlassRecipe.values.firstWhere(
    (recipe) => recipe.name == json['recipe'],
    orElse: () => const GlassLook().recipe,
  );
  double? number(String key, double min, double max) => switch (json[key]) {
    final num value => value.toDouble().clamp(min, max),
    _ => null,
  };
  return GlassLook(
    recipe: recipe,
    edges: glassPartsFrom(json['edges']),
    blur: number('blur', 0, GlassLook.maxBlur),
    tint: number('tint', GlassLook.minTint, GlassLook.maxTint),
    grain: number('grain', 0, GlassLook.maxGrain),
  );
}

String encodeThemeFile(CustomTheme theme) =>
    const JsonEncoder.withIndent('  ').convert(themeToJson(theme));

/// Null when [text] is not a theme. A role it lacks comes from the built-in of
/// its background's brightness, and keys it does not know are skipped, so a
/// file from a later version still opens.
CustomTheme? decodeThemeFile(String text, {required String id}) {
  final Object? json;
  try {
    json = jsonDecode(text.trim());
  } on FormatException {
    return null;
  }
  return themeFromJson(json, id: id);
}

CustomTheme? themeFromJson(Object? json, {required String id}) {
  if (json is! Map<String, Object?> || json['format'] != _format) return null;
  final entries = json['colors'];
  if (entries is! Map<String, Object?>) return null;

  final parsed = <ThemeRole, Color>{
    for (final role in ThemeRole.values)
      if (_parseColor(entries[role.name]) case final Color color) role: color,
  };
  if (parsed.isEmpty) return null;

  final background = parsed[ThemeRole.background];
  var colors = background != null && background.computeLuminance() >= 0.5
      ? AppColors.light
      : AppColors.dark;
  for (final MapEntry(key: role, value: color) in parsed.entries) {
    colors = role.apply(colors, color);
  }

  final name = json['name'];
  return CustomTheme(
    id: id,
    name: name is String ? _tidyName(name) : '',
    colors: colors,
    glass: _glassFromJson(json['glass']),
  );
}

String _tidyName(String name, {int limit = CustomTheme.nameLimit}) {
  final trimmed = name.trim();
  return trimmed.characters.length > limit
      ? trimmed.characters.take(limit).toString().trimRight()
      : trimmed;
}

/// [base] within the name limit, numbered from 2 while taken, its tail cut to
/// leave room for the number so that the name read back stays unique.
String freeThemeName(Iterable<String> taken, String base) {
  final used = taken.toSet();
  final fitted = _tidyName(base);
  if (!used.contains(fitted)) return fitted;
  for (var number = 2; ; number++) {
    final suffix = ' $number';
    final name =
        '${_tidyName(base, limit: CustomTheme.nameLimit - suffix.length)}$suffix';
    if (!used.contains(name)) return name;
  }
}

Color? _parseColor(Object? value) =>
    value is String ? parseHexColor(value) : null;
