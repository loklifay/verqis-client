import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/logging/app_logger.dart';
import 'app_themes.dart';
import 'theme_providers.dart';

const AppLogger _logger = AppLogger('look');

/// The look of a backup under [here], the choices made here winning key by key.
/// The galleries of own themes join and an unset slot takes the file's theme
/// when it made it over and fits the slot's brightness.
Map<String, Object?> mergeLookThemes(
  Map<String, Object?> here,
  Map<String, Object?> incoming,
) {
  final merged = <String, Object?>{...incoming, ...here};
  final mine = _gallery(here);
  final theirs = _gallery(incoming);

  final joined = <Map<String, Object?>>[...mine.raw];
  final brightnessOf = {
    for (final MapEntry(:key, :value) in mine.themes.entries)
      key: value.brightness,
  };
  final known = {
    for (final MapEntry(:key, :value) in mine.themes.entries)
      _content(value): key,
  };
  final renamed = <String, String>{};
  for (final entry in theirs.themes.entries) {
    final theme = entry.value;
    final twin = known[_content(theme)];
    if (twin != null) {
      renamed[entry.key] = twin;
      continue;
    }
    var id = entry.key;
    for (var copy = 2; brightnessOf.containsKey(id); copy++) {
      id = '${entry.key}-$copy';
    }
    renamed[entry.key] = id;
    brightnessOf[id] = theme.brightness;
    known[_content(theme)] = id;
    joined.add(<String, Object?>{...?theirs.entries[entry.key], 'id': id});
  }

  if (joined.length != mine.raw.length) {
    merged[customThemesPreferenceKey] = {'string': jsonEncode(joined)};
  }

  for (final (key, slot) in [
    (lightThemePreferenceKey, Brightness.light),
    (darkThemePreferenceKey, Brightness.dark),
  ]) {
    if (here.containsKey(key)) continue;
    final chosen = _text(incoming[key]);
    if (chosen == null || !chosen.startsWith(CustomTheme.idPrefix)) continue;
    final id = renamed[chosen];
    if (id != null && brightnessOf[id] == slot) {
      merged[key] = {'string': id};
    } else {
      merged.remove(key);
    }
  }
  return merged;
}

typedef _Gallery = ({
  List<Map<String, Object?>> raw,
  Map<String, Map<String, Object?>> entries,
  Map<String, CustomTheme> themes,
});

String? _text(Object? typed) => switch (typed) {
  {'string': final String value} => value,
  _ => null,
};

_Gallery _gallery(Map<String, Object?> look) {
  final raw = <Map<String, Object?>>[];
  final entries = <String, Map<String, Object?>>{};
  final themes = <String, CustomTheme>{};
  final stored = _text(look[customThemesPreferenceKey]);
  if (stored != null) {
    try {
      if (jsonDecode(stored) case final List<Object?> list) {
        for (final entry in list) {
          if (entry is! Map<String, Object?>) continue;
          final id = entry['id'];
          if (id is! String || !id.startsWith(CustomTheme.idPrefix)) continue;
          final theme = themeFromJson(entry, id: id);
          if (theme == null || themes.containsKey(id)) continue;
          raw.add(entry);
          entries[id] = entry;
          themes[id] = theme;
        }
      }
    } on FormatException catch (error, stackTrace) {
      _logger.warning('Themes of a copy are unreadable', error, stackTrace);
    }
  }
  return (raw: raw, entries: entries, themes: themes);
}

String _content(CustomTheme theme) => jsonEncode(themeToJson(theme));
