import 'dart:convert';

import 'icon_gradient.dart';
import '../../data/config/json_read.dart';

/// The names are an unchecked contract with the manifest aliases, the
/// generated resources and [iconGradientPresets], a test compares them.
enum AppIconMark {
  silhouette,
  legacy,
  ocean,
  sunset,
  mint,
  candy,
  lime,
  peach,
  grape,
  fire,
  ice,
  neon,
  berry,
  cosmic,
  spring,
  gold,
  aurora,
  bordeaux,
  mono;

  /// Null for the artwork and the silhouette.
  IconGradient? get gradient => iconGradientPresets[name];
}

/// Android only, Windows draws the icon on its own taskbar.
enum AppIconBackdrop {
  dark(0x171720),
  light(0xFAFAFA);

  const AppIconBackdrop(this.tile);

  /// 0xRRGGBB.
  final int tile;
}

/// The only launcher alias enabled at install, and the compiled-in icon.
const AppIconMark defaultAppIconMark = AppIconMark.sunset;
const AppIconBackdrop defaultAppIconBackdrop = AppIconBackdrop.dark;

String _silhouetteInk(AppIconBackdrop backdrop) =>
    backdrop == AppIconBackdrop.dark ? 'white' : 'black';

String launcherForeground(AppIconMark mark, AppIconBackdrop backdrop) =>
    mark == AppIconMark.silhouette ? _silhouetteInk(backdrop) : mark.name;

List<String> launcherForegrounds() => <String>[
  for (final backdrop in AppIconBackdrop.values) _silhouetteInk(backdrop),
  for (final mark in AppIconMark.values)
    if (mark != AppIconMark.silhouette) mark.name,
];

String launcherIcon(AppIconMark mark, AppIconBackdrop backdrop) =>
    'ic_launcher_${mark.name}_on_${backdrop.name}';

/// Relative to the Gradle namespace, against which the manifest resolves a
/// leading dot.
String launcherAlias(AppIconMark mark, AppIconBackdrop backdrop) =>
    'Launcher${_pascal(mark.name)}On${_pascal(backdrop.name)}';

/// Android finds the aliases by this prefix in its own manifest.
const String launcherAliasPrefix = 'Launcher';

String _pascal(String name) => name[0].toUpperCase() + name.substring(1);

/// The artwork's share of `assets/brand/mark.webp`.
/// Gradients are laid over this square, as the icon generator does.
const double brandMarkArtworkShare = 0.9375;

/// [custom] is remembered while a preset is in use.
class AppMarkSettings {
  const AppMarkSettings({
    this.mark = defaultAppIconMark,
    this.backdrop = defaultAppIconBackdrop,
    this.custom,
    this.useCustom = false,
  });

  final AppIconMark mark;
  final AppIconBackdrop backdrop;
  final IconGradient? custom;
  final bool useCustom;

  /// The in-app palette. The launcher cannot wear [custom] and keeps [mark].
  IconGradient? get palette => useCustom ? custom : mark.gradient;

  bool get isSilhouette => !useCustom && mark == AppIconMark.silhouette;

  bool get isArtwork => !useCustom && mark == AppIconMark.legacy;

  AppMarkSettings copyWith({
    AppIconMark? mark,
    AppIconBackdrop? backdrop,
    IconGradient? custom,
    bool? useCustom,
  }) => AppMarkSettings(
    mark: mark ?? this.mark,
    backdrop: backdrop ?? this.backdrop,
    custom: custom ?? this.custom,
    useCustom: useCustom ?? this.useCustom,
  );

  String encode() => jsonEncode(<String, Object?>{
    'mark': mark.name,
    'backdrop': backdrop.name,
    'custom': ?custom?.signature,
    'useCustom': useCustom,
  });

  /// Anything unreadable falls back to the default rather than throwing.
  static AppMarkSettings decode(String? stored) {
    if (stored == null) return const AppMarkSettings();
    final decoded = decodeJsonObject(stored);
    if (decoded == null) return const AppMarkSettings();
    final fields = Map<String, Object?>.of(decoded);

    final custom = switch (fields['custom']) {
      final String signature => IconGradient.parse(signature),
      _ => null,
    };
    return AppMarkSettings(
      mark: AppIconMark.values.firstWhere(
        (mark) => mark.name == fields['mark'],
        orElse: () => defaultAppIconMark,
      ),
      backdrop: AppIconBackdrop.values.firstWhere(
        (backdrop) => backdrop.name == fields['backdrop'],
        orElse: () => defaultAppIconBackdrop,
      ),
      custom: custom,
      useCustom: custom != null && fields['useCustom'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppMarkSettings &&
      other.mark == mark &&
      other.backdrop == backdrop &&
      other.custom == custom &&
      other.useCustom == useCustom;

  @override
  int get hashCode => Object.hash(mark, backdrop, custom, useCustom);
}
