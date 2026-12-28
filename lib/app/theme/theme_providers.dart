import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../desktop/desktop_providers.dart';
import '../../data/platform/platform_providers.dart';
import 'accent.dart';
import 'app_themes.dart';
import 'app_icon.dart';
import 'custom_font_providers.dart';
import 'wallpaper_providers.dart';
import 'tokens/tokens.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/settings/panel_frame.dart';
import '../navigation_tabs.dart';
import 'look_preferences.dart';

part 'theme_providers.g.dart';

const String _themeModeKey = 'appearance.themeMode';

/// Read only to carry the old black switch into the dark slot.
const String _legacyOledKey = 'appearance.oled';
const String lightThemePreferenceKey = 'appearance.lightTheme';
const String darkThemePreferenceKey = 'appearance.darkTheme';
const String customThemesPreferenceKey = 'appearance.customThemes';
const String _accentHueKey = 'appearance.accentHue';
const String _accentSaturationKey = 'appearance.accentSaturation';
const String _sidebarCollapsedKey = 'appearance.sidebarCollapsed';
const String _panelFrameKey = 'appearance.panelFrame';
const String _connectButtonOffsetKey = 'appearance.connectButtonOffset';
const String _connectedButtonOffsetKey = 'appearance.connectedButtonOffset';
const String appMarkPreferenceKey = 'appearance.appMark';
const String _homeFeaturesKey = 'appearance.homeFeatures';
const String _navigationTabsKey = 'appearance.navigationTabs';
const String _pairedListsSplitKey = 'appearance.pairedListsSplit';
const String _paneListWidthKey = 'appearance.paneListWidth';

const Set<String> appearancePreferenceKeys = <String>{
  _themeModeKey,
  _legacyOledKey,
  lightThemePreferenceKey,
  darkThemePreferenceKey,
  customThemesPreferenceKey,
  _accentHueKey,
  _accentSaturationKey,
  _sidebarCollapsedKey,
  _panelFrameKey,
  _connectButtonOffsetKey,
  _connectedButtonOffsetKey,
  appMarkPreferenceKey,
  _homeFeaturesKey,
  _navigationTabsKey,
  _pairedListsSplitKey,
  _paneListWidthKey,
  customFontKey,
  ...wallpaperPreferenceKeys,
};

const AppLogger _logger = AppLogger('appearance');

@Riverpod(keepAlive: true)
SharedPreferencesWithCache sharedPreferences(Ref ref) =>
    throw UnimplementedError('sharedPreferencesProvider must be overridden');

@Riverpod(keepAlive: true)
class ThemeModeController extends _$ThemeModeController {
  @override
  ThemeMode build() => ref
      .watch(lookPreferencesProvider)
      .named(ThemeMode.values, _themeModeKey, ThemeMode.system);

  Future<void> select(ThemeMode mode) async {
    if (state == mode) return;
    state = mode;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_themeModeKey, mode.name);
    await apply();
  }

  /// The system themes the window it shows before the first frame from its
  /// own copy of the mode.
  Future<void> apply() async {
    try {
      await ref.read(systemChannelProvider).setNightMode(switch (state) {
        ThemeMode.system => null,
        ThemeMode.light => Brightness.light,
        ThemeMode.dark => Brightness.dark,
      });
    } on AppFailure catch (failure) {
      _logger.failure('The platform would not take the theme mode', failure);
    }
  }
}

/// Percent of the free room, negative upwards. Integers, since `0.01` slider
/// steps overshoot the maximum and trip the slider's assertion.
@Riverpod(keepAlive: true)
class ConnectButtonOffsetController extends _$ConnectButtonOffsetController {
  /// Above the middle, since the eye counts the card below as frame.
  static const int fallback = -40;

  static const int minimum = -80;
  static const int maximum = 80;

  @override
  int build() =>
      ref.watch(lookPreferencesProvider).getInt(_connectButtonOffsetKey) ??
      fallback;

  Future<void> select(int percent) async {
    final chosen = percent.clamp(minimum, maximum);
    if (state == chosen) return;
    state = chosen;
    await ref
        .read(sharedPreferencesProvider)
        .persistInt(_connectButtonOffsetKey, chosen);
  }
}

/// Off by default: the row is for whoever wants the home screen to say it.
@Riverpod(keepAlive: true)
class HomeFeaturesShownController extends _$HomeFeaturesShownController {
  @override
  bool build() =>
      ref.watch(lookPreferencesProvider).getBool(_homeFeaturesKey) ?? false;

  Future<void> set({required bool shown}) async {
    if (state == shown) return;
    state = shown;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(_homeFeaturesKey, shown);
  }
}

/// The offset while the tunnel is up, unset it follows the idle one.
@Riverpod(keepAlive: true)
class ConnectedButtonOffsetController
    extends _$ConnectedButtonOffsetController {
  @override
  int build() =>
      ref.watch(lookPreferencesProvider).getInt(_connectedButtonOffsetKey) ??
      ref.watch(connectButtonOffsetControllerProvider);

  Future<void> select(int percent) async {
    final chosen = percent.clamp(
      ConnectButtonOffsetController.minimum,
      ConnectButtonOffsetController.maximum,
    );
    if (state == chosen) return;
    state = chosen;
    await ref
        .read(sharedPreferencesProvider)
        .persistInt(_connectedButtonOffsetKey, chosen);
  }
}

/// The optional places of the navigation panel, home and settings are
/// always there.
@Riverpod(keepAlive: true)
class NavigationTabsController extends _$NavigationTabsController {
  @override
  PanelPlaces build() => switch (ref
      .watch(lookPreferencesProvider)
      .getStringList(_navigationTabsKey)) {
    final stored? => PanelPlaces.decode(stored),
    null => PanelPlaces.fallback,
  };

  /// A tab standing elsewhere leaves its place empty, null empties [place].
  Future<void> put(int place, AppTab? tab) => _select(state.put(place, tab));

  Future<void> move(int from, int to) => _select(state.move(from, to));

  /// See [PanelPlaces.reorder].
  Future<void> reorder(int from, int to) => _select(state.reorder(from, to));

  Future<void> _select(PanelPlaces places) async {
    if (places == state) return;
    state = places;
    await ref
        .read(sharedPreferencesProvider)
        .persistStringList(_navigationTabsKey, places.encode());
  }
}

/// Only matters in a window wide enough for the full panel.
@Riverpod(keepAlive: true)
class SidebarCollapsedController extends _$SidebarCollapsedController {
  @override
  bool build() =>
      ref.watch(lookPreferencesProvider).getBool(_sidebarCollapsedKey) ?? false;

  Future<void> toggle() async {
    state = !state;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(_sidebarCollapsedKey, state);
  }
}

/// The start list's percent of the room two paired lists share. One for every
/// screen, so the lists stand alike wherever they appear.
@Riverpod(keepAlive: true)
class PairedListsSplitController extends _$PairedListsSplitController {
  static const int middle = 50;
  static const int minimum = 20;
  static const int maximum = 80;

  @override
  int build() =>
      ref.watch(lookPreferencesProvider).getInt(_pairedListsSplitKey) ?? middle;

  Future<void> select(int percent) async {
    final chosen = percent.clamp(minimum, maximum);
    if (state == chosen) return;
    state = chosen;
    await ref
        .read(sharedPreferencesProvider)
        .persistInt(_pairedListsSplitKey, chosen);
  }
}

/// Logical pixels of the list that stands beside the screens it opens: the
/// list keeps its width as the window grows.
@Riverpod(keepAlive: true)
class PaneListWidthController extends _$PaneListWidthController {
  static const int fallback = 360;
  static const int minimum = 300;
  static const int maximum = 600;

  @override
  int build() =>
      ref.watch(lookPreferencesProvider).getInt(_paneListWidthKey) ?? fallback;

  Future<void> select(int width) async {
    final chosen = width.clamp(minimum, maximum);
    if (state == chosen) return;
    state = chosen;
    await ref
        .read(sharedPreferencesProvider)
        .persistInt(_paneListWidthKey, chosen);
  }
}

@Riverpod(keepAlive: true)
class PanelFrameController extends _$PanelFrameController {
  @override
  PanelFrame build() => ref
      .watch(lookPreferencesProvider)
      .named(PanelFrame.values, _panelFrameKey, PanelFrame.attached);

  Future<void> select(PanelFrame frame) async {
    if (state == frame) return;
    state = frame;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_panelFrameKey, frame.name);
  }
}

/// One setting for the in-app mark, the launcher and the window icon. The
/// setting is the record: the Android alias does not survive a reinstall, and
/// the Windows icon lives only as long as the window.
@Riverpod(keepAlive: true)
class AppMarkController extends _$AppMarkController {
  @override
  AppMarkSettings build() => AppMarkSettings.decode(
    ref.watch(lookPreferencesProvider).getString(appMarkPreferenceKey),
  );

  Future<void> select(AppMarkSettings settings) async {
    if (state == settings) return;
    final before = state;
    state = settings;

    await ref
        .read(sharedPreferencesProvider)
        .persistString(appMarkPreferenceKey, settings.encode());
    await applySince(before);
  }

  /// After the stored mark changed from [before], as a restored backup does.
  /// The launcher only when the icon it shows is another.
  Future<void> applySince(AppMarkSettings before) async {
    if (state == before) return;
    await apply(
      launcher: state.mark != before.mark || state.backdrop != before.backdrop,
    );
  }

  /// [launcher] false skips the launcher, whose icon switch can lose shortcuts
  /// placed by hand. Failures are logged and dropped.
  Future<void> apply({bool launcher = true}) async {
    try {
      if (Platform.isAndroid) {
        if (!launcher) return;
        await ref
            .read(systemChannelProvider)
            .setLauncherIcon(launcherAlias(state.mark, state.backdrop));
      } else if (Platform.isWindows) {
        await _drawWindowIcon();
      }
    } on Object catch (error, stackTrace) {
      _logger.warning('Failed to apply the mark', error, stackTrace);
    }
  }

  bool _windowIconOwed = false;
  bool _drawingWindowIcon = false;

  /// One drawing at a time, of the latest mark and system theme: an older one
  /// finishing late would otherwise take the newer file away and stand in its
  /// place.
  Future<void> _drawWindowIcon() async {
    _windowIconOwed = true;
    if (_drawingWindowIcon) return;
    _drawingWindowIcon = true;
    try {
      while (_windowIconOwed) {
        _windowIconOwed = false;
        final icon = await ref
            .read(windowIconProvider)
            .write(
              state,
              brightness: ui.PlatformDispatcher.instance.platformBrightness,
            );
        if (icon != null && !_windowIconOwed) {
          await ref.read(desktopWindowProvider).setIcon(icon);
        }
      }
    } finally {
      _drawingWindowIcon = false;
    }
  }
}

/// The theme each brightness wears: a [BuiltInTheme] by name or a
/// [CustomTheme] by id.
@Riverpod(keepAlive: true)
class ThemeSlotController extends _$ThemeSlotController {
  @override
  String build(Brightness slot) {
    final preferences = ref.watch(lookPreferencesProvider);
    return switch (slot) {
      Brightness.light =>
        preferences.getString(lightThemePreferenceKey) ??
            BuiltInTheme.light.name,
      Brightness.dark =>
        preferences.getString(darkThemePreferenceKey) ??
            (preferences.getBool(_legacyOledKey) ?? false
                ? BuiltInTheme.black.name
                : BuiltInTheme.dark.name),
    };
  }

  /// A mode fixed to the other brightness turns to this one, or the choice
  /// would not show. Both change before the first await, so a reveal opens on
  /// the finished theme.
  Future<void> select(String id) async {
    final mode = ref.read(themeModeControllerProvider);
    final shows = switch (slot) {
      Brightness.light => ThemeMode.light,
      Brightness.dark => ThemeMode.dark,
    };
    final preferences = ref.read(sharedPreferencesProvider);
    final key = switch (slot) {
      Brightness.light => lightThemePreferenceKey,
      Brightness.dark => darkThemePreferenceKey,
    };
    state = id;
    await Future.wait([
      if (mode != ThemeMode.system && mode != shows)
        ref.read(themeModeControllerProvider.notifier).select(shows),
      // A built-in picked over the same fallback is a choice too.
      if (preferences.getString(key) != id) preferences.persistString(key, id),
    ]);
  }
}

@Riverpod(keepAlive: true)
class CustomThemesController extends _$CustomThemesController {
  bool _previewed = false;

  @override
  List<CustomTheme> build() {
    _previewed = false;
    final stored = ref
        .watch(lookPreferencesProvider)
        .getString(customThemesPreferenceKey);
    if (stored == null) return const [];
    try {
      final entries = jsonDecode(stored);
      if (entries is! List<Object?>) return const [];
      return [
        for (final entry in entries)
          if (entry case {'id': final String id}
              when id.startsWith(CustomTheme.idPrefix))
            ?themeFromJson(entry, id: id),
      ];
    } on FormatException catch (error, stackTrace) {
      _logger.warning('Stored themes are unreadable', error, stackTrace);
      return const [];
    }
  }

  String freshId() {
    var stamp = DateTime.now().microsecondsSinceEpoch;
    String id() => '${CustomTheme.idPrefix}${stamp.toRadixString(36)}';
    while (state.any((theme) => theme.id == id())) {
      stamp++;
    }
    return id();
  }

  Future<void> save(CustomTheme theme) {
    preview(theme);
    return _persist();
  }

  /// Worn at once and stored by [keep], as [HazeLookController.preview].
  void preview(CustomTheme theme) {
    final index = state.indexWhere((stored) => stored.id == theme.id);
    state = index < 0 ? [...state, theme] : ([...state]..[index] = theme);
    _previewed = true;
  }

  Future<void> keep() async {
    if (_previewed) await _persist();
  }

  /// A slot that wore it falls back to its built-in, answers with those slots.
  Future<Set<Brightness>> remove(String id) => removeAll({id});

  /// [remove] of several themes in one write.
  Future<Set<Brightness>> removeAll(Set<String> ids) async {
    state = [
      for (final theme in state)
        if (!ids.contains(theme.id)) theme,
    ];
    await _persist();
    final preferences = ref.read(sharedPreferencesProvider);
    final wornBy = <Brightness>{};
    for (final slot in Brightness.values) {
      if (!ids.contains(ref.read(themeSlotControllerProvider(slot)))) continue;
      wornBy.add(slot);
      await preferences.forget(_slotKey(slot));
      ref.invalidate(themeSlotControllerProvider(slot));
    }
    return wornBy;
  }

  /// Undoes [remove]: the theme returns to [index] and to the slots that wore
  /// it and still name none, leaving the mode as it is.
  Future<void> putBack(
    CustomTheme theme, {
    required int index,
    required Set<Brightness> wornBy,
  }) async {
    state = [...state]..insert(index.clamp(0, state.length), theme);
    await _persist();
    final preferences = ref.read(sharedPreferencesProvider);
    for (final slot in wornBy) {
      if (preferences.getString(_slotKey(slot)) != null) continue;
      await preferences.persistString(_slotKey(slot), theme.id);
      ref.invalidate(themeSlotControllerProvider(slot));
    }
  }

  static String _slotKey(Brightness slot) => switch (slot) {
    Brightness.light => lightThemePreferenceKey,
    Brightness.dark => darkThemePreferenceKey,
  };

  Future<void> _persist() {
    _previewed = false;
    return ref
        .read(sharedPreferencesProvider)
        .persistString(
          customThemesPreferenceKey,
          jsonEncode([
            for (final theme in state) themeToJson(theme, withId: true),
          ]),
        );
  }
}

@Riverpod(keepAlive: true)
AppColors themePalette(Ref ref, Brightness slot) => resolveSlotPalette(
  slot: slot,
  chosen: ref.watch(themeSlotControllerProvider(slot)),
  custom: ref.watch(customThemesControllerProvider),
  accent: ref.watch(accentControllerProvider),
);

/// The accent of the theme a brightness wears: the shared one on a built-in,
/// the theme's own on a custom one, where the theme keeps the result.
@Riverpod(keepAlive: true)
class SlotAccentController extends _$SlotAccentController {
  @override
  AccentSettings build(Brightness slot) {
    final custom = _customTheme();
    if (custom == null) return ref.watch(accentControllerProvider);
    final fill = HSLColor.fromColor(custom.colors.accent);
    return AccentSettings(hue: fill.hue, saturation: fill.saturation);
  }

  CustomTheme? _customTheme() {
    final chosen = ref.watch(themeSlotControllerProvider(slot));
    for (final theme in ref.watch(customThemesControllerProvider)) {
      if (theme.id == chosen && theme.brightness == slot) return theme;
    }
    return null;
  }

  Future<void> select(AccentSettings accent) {
    preview(accent);
    return keep();
  }

  /// Worn at once and stored by [keep].
  void preview(AccentSettings accent) {
    final custom = _customTheme();
    if (custom == null) {
      ref.read(accentControllerProvider.notifier).preview(accent);
      return;
    }
    final resolved = resolveAccent(accent, custom.colors);
    ref
        .read(customThemesControllerProvider.notifier)
        .preview(
          custom.copyWith(
            colors: custom.colors.copyWith(
              accent: resolved.fill,
              accentText: resolved.text,
              onAccent: resolved.onFill,
            ),
          ),
        );
  }

  /// Stores what was previewed, even when the slot has changed its theme since.
  Future<void> keep() => Future.wait([
    ref.read(customThemesControllerProvider.notifier).keep(),
    ref.read(accentControllerProvider.notifier).keep(),
  ]);
}

@Riverpod(keepAlive: true)
class AccentController extends _$AccentController {
  bool _previewed = false;

  @override
  AccentSettings build() {
    _previewed = false;
    final preferences = ref.watch(lookPreferencesProvider);
    final hue = preferences.getDouble(_accentHueKey);
    final saturation = preferences.getDouble(_accentSaturationKey);
    if (hue == null || saturation == null) return AccentSettings.neutral;
    return AccentSettings(
      hue: hue.clamp(0, 360),
      saturation: saturation.clamp(0, 1),
    );
  }

  Future<void> select(AccentSettings accent) {
    preview(accent);
    return keep();
  }

  /// Worn at once and stored by [keep].
  void preview(AccentSettings accent) {
    if (state == accent) return;
    state = accent;
    _previewed = true;
  }

  Future<void> keep() async {
    if (!_previewed) return;
    _previewed = false;
    final accent = state;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistDouble(_accentHueKey, accent.hue);
    await preferences.persistDouble(_accentSaturationKey, accent.saturation);
  }
}
