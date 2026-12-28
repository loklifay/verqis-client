import 'dart:convert';
import 'dart:io';

import '../../core/file_paths.dart';
import '../../core/file_writes.dart';
import '../../core/logging/app_logger.dart';
import 'preferences_migration.dart';

const AppLogger _logger = AppLogger('settings');

/// The `shared_preferences_windows` file, re-read on every call: the plugin
/// caches it per process and would overwrite the console binary's changes.
final class PreferencesDocument {
  const PreferencesDocument(this.file);

  factory PreferencesDocument.inside(Directory directory) =>
      PreferencesDocument(File(pathIn(directory.path, fileName)));

  static const String fileName = 'shared_preferences.json';

  final File file;

  Map<String, Object?> read() => switch (_load()) {
    _Loaded(:final entries) => entries,
    _ => const <String, Object?>{},
  };

  /// False when nothing was written. Locked against the other process, since
  /// both replace the file whole. A document that could not be opened is left
  /// alone, one that cannot be parsed is moved aside.
  bool update(void Function(Map<String, Object?> entries) change) =>
      _replace((entries) {
        change(entries);
        return true;
      });

  /// [update] that writes only what [change] answers true for.
  bool _replace(bool Function(Map<String, Object?> entries) change) {
    try {
      return underFileLockSync(file, () {
        final Map<String, Object?> entries;
        switch (_load()) {
          case _Loaded(entries: final loaded):
            entries = Map<String, Object?>.of(loaded);
          case _Unopened():
            return false;
          case _Unparsed():
            file.renameSync('${file.path}.unreadable');
            entries = <String, Object?>{};
        }
        if (!change(entries)) return false;
        replaceFileSync(file, utf8.encode(jsonEncode(entries)));
        return true;
      });
    } on FileSystemException catch (error) {
      _logger.error('The settings document was not written', error);
      return false;
    }
  }

  _Load _load() {
    if (!file.existsSync()) return const _Loaded(<String, Object?>{});
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, Object?>) return _Loaded(decoded);
      _logger.warning('The settings document is not an object');
    } on FormatException catch (error) {
      _logger.error('The settings document cannot be read', error);
    } on FileSystemException catch (error) {
      _logger.error('The settings document cannot be opened', error);
      return const _Unopened();
    }
    return const _Unparsed();
  }

  /// [migratePreferences] in one write, none for a document of this version or
  /// of a newer one.
  void migrate() {
    if (read()[storageVersionKey] == preferencesVersion) return;
    _replace(migratePreferences);
  }
}

sealed class _Load {
  const _Load();
}

final class _Loaded extends _Load {
  const _Loaded(this.entries);

  final Map<String, Object?> entries;
}

final class _Unopened extends _Load {
  const _Unopened();
}

final class _Unparsed extends _Load {
  const _Unparsed();
}
