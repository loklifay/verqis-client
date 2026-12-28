/// Amnezia is loose about JSON types: `port` and `mtu` come as numbers or
/// strings depending on where the config came from.
library;

import 'dart:convert';

/// Null for text that is not JSON or not an object.
Map<String, Object?>? decodeJsonObject(String text) {
  try {
    return switch (jsonDecode(text)) {
      final Map<String, Object?> json => json,
      _ => null,
    };
  } on FormatException {
    return null;
  }
}

/// A deep copy of decoded JSON, every map and list in it open to changes.
Map<String, Object?> jsonObjectCopy(Map<String, Object?> json) => {
  for (final MapEntry(:key, :value) in json.entries) key: _jsonCopy(value),
};

Object? _jsonCopy(Object? value) => switch (value) {
  final Map<String, Object?> map => jsonObjectCopy(map),
  final List<Object?> list => [for (final item in list) _jsonCopy(item)],
  _ => value,
};

String? readString(Map<String, Object?> json, String key) {
  final value = json[key];
  return switch (value) {
    final String text => text.isEmpty ? null : text,
    final num number => number.toString(),
    final bool flag => '$flag',
    _ => null,
  };
}

/// Null for a name none of [values] carries, an absent one included.
T? enumNamed<T extends Enum>(List<T> values, String? name) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  return null;
}

int? readInt(Map<String, Object?> json, String key) {
  final value = json[key];
  return switch (value) {
    final int number => number,
    final num number => number.toInt(),
    final String text => int.tryParse(text.trim()),
    _ => null,
  };
}

bool? readBool(Map<String, Object?> json, String key) {
  final value = json[key];
  return switch (value) {
    final bool flag => flag,
    final num number => number != 0,
    'true' || '1' => true,
    'false' || '0' => false,
    _ => null,
  };
}

List<String> readStringList(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! List) return const [];
  return [
    for (final entry in value)
      if (entry is String && entry.isNotEmpty) entry,
  ];
}

Map<String, Object?> readObject(Map<String, Object?> json, String key) {
  final value = json[key];
  return value is Map<String, Object?> ? value : const {};
}

List<Map<String, Object?>> readObjectList(
  Map<String, Object?> json,
  String key,
) {
  final value = json[key];
  if (value is! List) return const [];
  return [
    for (final entry in value)
      if (entry is Map<String, Object?>) entry,
  ];
}

/// Leaves the key absent rather than an explicit `null` the original never
/// writes.
void writeIfPresent(Map<String, Object?> json, String key, Object? value) {
  if (value == null) return;
  if (value is String && value.isEmpty) return;
  if (value is List && value.isEmpty) return;
  json[key] = value;
}
