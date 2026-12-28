import 'package:meta/meta.dart';

import '../../core/collections.dart';
import '../../core/result.dart';
import '../storage/secure_store.dart';
import 'config_keys.dart';
import 'json_read.dart';

abstract final class _SavedSetKeys {
  static const String sets = 'Awg/savedSets';
}

@immutable
final class SavedAwgSet {
  const SavedAwgSet({required this.name, required this.settings});

  final String name;
  final Map<String, Object?> settings;

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'settings': settings,
  };

  static SavedAwgSet? fromJson(Map<String, Object?> json) {
    final name = readString(json, 'name');
    if (name == null) return null;
    final settings = readObject(json, 'settings');
    return settings.isEmpty
        ? null
        : SavedAwgSet(name: name, settings: settings);
  }
}

/// Newest first. A save under an existing name replaces it, since two rows with
/// one name cannot be told apart.
@immutable
final class SavedAwgSets {
  const SavedAwgSets(this.sets);

  static const SavedAwgSets empty = SavedAwgSets(<SavedAwgSet>[]);

  final List<SavedAwgSet> sets;

  bool get isEmpty => sets.isEmpty;

  SavedAwgSets saved(String name, Map<String, Object?> settings) =>
      SavedAwgSets(<SavedAwgSet>[
        SavedAwgSet(name: name, settings: _copy(settings)),
        for (final entry in sets)
          if (entry.name != name) entry,
      ]);

  SavedAwgSets removed(String name) => SavedAwgSets(<SavedAwgSet>[
    for (final entry in sets)
      if (entry.name != name) entry,
  ]);

  List<Object?> toJson() => [for (final entry in sets) entry.toJson()];

  static SavedAwgSets fromJson(Object? stored) {
    if (stored is! List) return empty;
    return SavedAwgSets(<SavedAwgSet>[
      for (final entry in stored)
        if (entry is Map<String, Object?>)
          if (SavedAwgSet.fromJson(entry) case final SavedAwgSet set) set,
    ]);
  }

  /// What a backup holds of them.
  static int countIn(Map<String, Object?> entries) =>
      fromJson(entries[_SavedSetKeys.sets]).sets.length;

  /// Sets of ours win over the file's under the same name.
  static Map<String, Object?> merged(
    Map<String, Object?> here,
    Map<String, Object?> incoming,
  ) {
    return <String, Object?>{
      _SavedSetKeys.sets: SavedAwgSets(
        mergedByKey(
          fromJson(here[_SavedSetKeys.sets]).sets,
          fromJson(incoming[_SavedSetKeys.sets]).sets,
          (set) => set.name,
        ),
      ).toJson(),
    };
  }

  static bool ownsKey(String key) => key == _SavedSetKeys.sets;

  /// A copy: the screen that passed the map keeps editing it.
  static Map<String, Object?> _copy(Map<String, Object?> settings) =>
      <String, Object?>{
        for (final key in ConfigKeys.awgProtocolKeys)
          if (readString(settings, key) case final String value) key: value,
      };
}

final class SavedAwgSetsRepository {
  const SavedAwgSetsRepository(this._store);

  final SecureStore _store;

  Future<Result<SavedAwgSets>> load() async {
    switch (await _store.load()) {
      case Success(:final value):
        return Result.success(SavedAwgSets.fromJson(value[_SavedSetKeys.sets]));
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }

  Future<Result<void>> save(SavedAwgSets sets) =>
      _store.save(<String, Object?>{_SavedSetKeys.sets: sets.toJson()});
}
