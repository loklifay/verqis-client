import 'package:shared_preferences/shared_preferences.dart';

import 'preference_reader.dart';

final class CachedPreferenceReader implements PreferenceReader {
  const CachedPreferenceReader(this.preferences);

  final SharedPreferencesWithCache preferences;

  @override
  bool? getBool(String key) => preferences.getBool(key);

  @override
  int? getInt(String key) => preferences.getInt(key);

  @override
  double? getDouble(String key) => preferences.getDouble(key);

  @override
  String? getString(String key) => preferences.getString(key);

  @override
  List<String>? getStringList(String key) => preferences.getStringList(key);
}
