import 'package:shared_preferences/shared_preferences.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../storage/secure_store.dart';

const AppLogger _logger = AppLogger('settings');

const String settingsTilesPreferenceKey = 'settings.tiles';

/// Where a backup carries the tiles over the settings' groups.
const String settingsTilesBackupKey = 'Verqis/settingsTiles';

/// The picture inside the connect button, as `ChosenIcon.storedValue`. A backup
/// reads it out of the look to carry the picture too.
const String connectButtonPictureKey = 'appearance.connectButtonPicture';

/// Where a backup carries the look of the app.
const String lookBackupKey = 'Verqis/look';

/// One string list of the preferences, read and written by a backup as the
/// one entry [entryKey] of a document.
final class PreferenceListStore implements SecureStore {
  const PreferenceListStore(
    this._preferences, {
    required this.preferenceKey,
    required this.entryKey,
  });

  final SharedPreferencesWithCache _preferences;
  final String preferenceKey;
  final String entryKey;

  @override
  Future<Result<Map<String, Object?>>> load() async {
    final stored = _preferences.getStringList(preferenceKey);
    return Result.success({entryKey: ?stored});
  }

  @override
  Future<Result<void>> save(Map<String, Object?> entries) async {
    try {
      switch (entries[entryKey]) {
        case final List<Object?> list:
          await _preferences.setStringList(preferenceKey, [
            for (final item in list)
              if (item is String) item,
          ]);
        default:
          await _preferences.remove(preferenceKey);
      }
      return const Result.success(null);
    } on Exception catch (error) {
      _logger.warning('$preferenceKey could not be stored', error);
      return const Result.failure(
        StorageFailure(StorageFailureReason.writeFailed),
      );
    }
  }

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) => updateBySaving(this, change);
}

/// The preferences named in [keys], read and written by a backup as one entry
/// [entryKey]. Each value keeps its type, which JSON alone would not.
final class PreferenceMapStore implements SecureStore {
  const PreferenceMapStore(
    this._preferences, {
    required this.keys,
    required this.entryKey,
  });

  final SharedPreferencesWithCache _preferences;
  final Set<String> keys;
  final String entryKey;

  @override
  Future<Result<Map<String, Object?>>> load() async {
    final values = <String, Object?>{
      for (final key in keys) key: ?_typed(_preferences.get(key)),
    };
    return Result.success({if (values.isNotEmpty) entryKey: values});
  }

  /// What the entry does not name is cleared: this is the whole look.
  @override
  Future<Result<void>> save(Map<String, Object?> entries) async {
    final values = switch (entries[entryKey]) {
      final Map<String, Object?> map => map,
      _ => const <String, Object?>{},
    };
    try {
      for (final key in keys) {
        switch (values[key]) {
          case {'bool': final bool value}:
            await _preferences.setBool(key, value);
          case {'int': final int value}:
            await _preferences.setInt(key, value);
          case {'double': final num value}:
            await _preferences.setDouble(key, value.toDouble());
          case {'string': final String value}:
            await _preferences.setString(key, value);
          case {'strings': final List<Object?> value}:
            await _preferences.setStringList(key, [
              for (final item in value)
                if (item is String) item,
            ]);
          default:
            await _preferences.remove(key);
        }
      }
      return const Result.success(null);
    } on Exception catch (error) {
      _logger.warning('$entryKey could not be stored', error);
      return const Result.failure(
        StorageFailure(StorageFailureReason.writeFailed),
      );
    }
  }

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) => updateBySaving(this, change);

  static Map<String, Object?>? _typed(Object? value) => switch (value) {
    final bool value => {'bool': value},
    final int value => {'int': value},
    final double value => {'double': value},
    final String value => {'string': value},
    final List<String> value => {'strings': value},
    _ => null,
  };
}
