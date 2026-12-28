import 'package:shared_preferences/shared_preferences.dart';

import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('settings');

/// Failures are logged, not thrown: the controller already holds the value.
extension PreferenceWrites on SharedPreferencesWithCache {
  Future<void> persistBool(String key, bool value) =>
      _logged(key, () => setBool(key, value));

  Future<void> persistInt(String key, int value) =>
      _logged(key, () => setInt(key, value));

  Future<void> persistDouble(String key, double value) =>
      _logged(key, () => setDouble(key, value));

  Future<void> persistString(String key, String value) =>
      _logged(key, () => setString(key, value));

  Future<void> persistStringList(String key, List<String> value) =>
      _logged(key, () => setStringList(key, value));

  Future<void> forget(String key) => _logged(key, () => remove(key));

  /// Whether the disk kept [value]. A refused one leaves the cache too, so no
  /// reader sees what the next start will not.
  Future<bool> keepBool(String key, bool value) =>
      _kept(key, getBool(key), () => setBool(key, value), setBool);

  Future<bool> keepString(String key, String value) =>
      _kept(key, getString(key), () => setString(key, value), setString);

  Future<bool> keepRemoved(String key) =>
      _kept(key, getString(key), () => remove(key), setString);

  Future<bool> _kept<T extends Object>(
    String key,
    T? before,
    Future<void> Function() write,
    Future<void> Function(String key, T value) restore,
  ) async {
    try {
      await write();
      return true;
    } on Exception catch (error, stackTrace) {
      _logger.warning('Failed to persist $key', error, stackTrace);
      await _logged(
        key,
        () => before == null ? remove(key) : restore(key, before),
      );
      return false;
    }
  }
}

Future<void> _logged(String key, Future<void> Function() write) async {
  try {
    await write();
  } on Exception catch (error, stackTrace) {
    _logger.warning('Failed to persist $key', error, stackTrace);
  }
}
