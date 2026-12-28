import 'dart:io';

import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import 'preferences_document.dart';

/// Replaces `SharedPreferencesAsyncWindows`, whose per-process cache would
/// lose the console binary's changes.
final class DocumentPreferencesStore extends SharedPreferencesAsyncPlatform {
  DocumentPreferencesStore(this.document);

  final PreferencesDocument document;

  @override
  Future<void> setString(
    String key,
    String value,
    SharedPreferencesOptions _,
  ) => _set(key, value);

  @override
  Future<void> setBool(String key, bool value, SharedPreferencesOptions _) =>
      _set(key, value);

  @override
  Future<void> setDouble(
    String key,
    double value,
    SharedPreferencesOptions _,
  ) => _set(key, value);

  @override
  Future<void> setInt(String key, int value, SharedPreferencesOptions _) =>
      _set(key, value);

  @override
  Future<void> setStringList(
    String key,
    List<String> value,
    SharedPreferencesOptions _,
  ) => _set(key, value);

  @override
  Future<String?> getString(String key, SharedPreferencesOptions _) async =>
      document.read()[key] as String?;

  @override
  Future<bool?> getBool(String key, SharedPreferencesOptions _) async =>
      document.read()[key] as bool?;

  @override
  Future<double?> getDouble(String key, SharedPreferencesOptions _) async =>
      document.read()[key] as double?;

  @override
  Future<int?> getInt(String key, SharedPreferencesOptions _) async =>
      document.read()[key] as int?;

  @override
  Future<List<String>?> getStringList(
    String key,
    SharedPreferencesOptions _,
  ) async => (document.read()[key] as List<Object?>?)?.cast<String>().toList();

  @override
  Future<Set<String>> getKeys(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async => (await getPreferences(parameters, options)).keys.toSet();

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions _,
  ) async {
    final allowList = parameters.filter.allowList;
    return <String, Object>{
      for (final entry in document.read().entries)
        if (entry.value != null && (allowList?.contains(entry.key) ?? true))
          entry.key: entry.value!,
    };
  }

  @override
  Future<void> clear(
    ClearPreferencesParameters parameters,
    SharedPreferencesOptions _,
  ) async {
    final allowList = parameters.filter.allowList;
    _written(
      document.update(
        (entries) => entries.removeWhere(
          (key, _) => allowList == null || allowList.contains(key),
        ),
      ),
    );
  }

  Future<void> _set(String key, Object value) async =>
      _written(document.update((entries) => entries[key] = value));

  /// Thrown as the stock plugin throws, so the caller learns the value is not
  /// on disk.
  void _written(bool written) {
    if (!written) {
      throw FileSystemException(
        'The settings document was not written',
        document.file.path,
      );
    }
  }
}
