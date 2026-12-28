import 'package:shared_preferences/shared_preferences.dart';

import '../../core/logging/app_logger.dart';
import 'preferences_migration.dart';

const AppLogger _logger = AppLogger('settings');

/// Runs before any setting is read. A failure is logged and the store left
/// as it is.
Future<void> migrateStoredPreferences(
  SharedPreferencesAsync store, {
  int target = preferencesVersion,
  Map<int, PreferencesStep> steps = preferencesSteps,
}) async {
  try {
    if (await store.getInt(storageVersionKey) == target) return;
    final before = await store.getAll();
    final after = Map<String, Object?>.of(before);
    if (!migratePreferences(after, target: target, steps: steps)) return;

    // Writes before removals and the version last, so a failure halfway reruns.
    for (final MapEntry(:key, :value) in after.entries) {
      if (key == storageVersionKey) continue;
      if (before[key] != value) await _write(store, key, value);
    }
    for (final key in before.keys) {
      if (!after.containsKey(key)) await store.remove(key);
    }
    await _write(store, storageVersionKey, after[storageVersionKey]);
  } on Exception catch (error, stackTrace) {
    _logger.error('The settings could not be migrated', error, stackTrace);
  }
}

Future<void> _write(SharedPreferencesAsync store, String key, Object? value) =>
    switch (value) {
      null => store.remove(key),
      final bool value => store.setBool(key, value),
      final int value => store.setInt(key, value),
      final double value => store.setDouble(key, value),
      final String value => store.setString(key, value),
      final List<String> value => store.setStringList(key, value),
      _ => throw ArgumentError.value(value, key, 'Not a value the store keeps'),
    };
