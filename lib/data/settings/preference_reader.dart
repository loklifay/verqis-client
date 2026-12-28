/// `SharedPreferencesWithCache`'s method names, so the window adapts it
/// trivially and the console binary passes its document.
abstract interface class PreferenceReader {
  bool? getBool(String key);

  int? getInt(String key);

  double? getDouble(String key);

  String? getString(String key);

  List<String>? getStringList(String key);
}

final class MapPreferences implements PreferenceReader {
  const MapPreferences(this.entries);

  final Map<String, Object?> entries;

  @override
  bool? getBool(String key) => entries[key] as bool?;

  @override
  int? getInt(String key) => entries[key] as int?;

  @override
  double? getDouble(String key) => entries[key] as double?;

  @override
  String? getString(String key) => entries[key] as String?;

  @override
  List<String>? getStringList(String key) =>
      (entries[key] as List<Object?>?)?.cast<String>().toList();
}
