import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../core/digest.dart';
import '../../core/file_paths.dart';
import '../../core/logging/app_logger.dart';

/// Files of one directory, each named by the SHA-256 of its own bytes, so a
/// name never outlives its content.
abstract base class DigestFileStore<K extends Object> {
  /// [one] and [all] name the files in the log.
  DigestFileStore(
    this._root, {
    required this._directoryName,
    required this._nameOf,
    required this._keyOf,
    required this._digestOf,
    required this._logger,
    required this._one,
    required this._all,
  });

  /// Null where no plugin answers, which means no files, not a broken store.
  final Future<Directory?> Function() _root;

  final String _directoryName;
  final String Function(K key) _nameOf;

  /// Null for a name that is not one of these files.
  final K? Function(String name) _keyOf;

  final String Function(K key) _digestOf;
  final AppLogger _logger;
  final String _one;
  final String _all;

  /// By file name, the version last hashed and whether it matched.
  final Map<String, (_FileVersion, bool)> _hashed = {};

  Future<Directory?> get _directory async {
    final root = await _root();
    return root == null ? null : Directory(pathIn(root.path, _directoryName));
  }

  Future<bool> reachable() async => await _directory != null;

  /// By name alone, without the files already found damaged.
  Future<Set<K>> held() async {
    final directory = await _directory;
    if (directory == null || !await directory.exists()) return const {};
    final held = <K>{};
    await for (final entry in directory.list()) {
      final name = entry.uri.pathSegments.last;
      final key = _keyOf(name);
      if (key == null) continue;
      if (_hashed[name] case (final version, false)
          when version == _versionOf(await entry.stat())) {
        continue;
      }
      held.add(key);
    }
    return held;
  }

  /// Those of [keys] whose bytes still hash to their name. A file is hashed
  /// once per version, so asking before every session reads it once.
  Future<Set<K>> intact(Set<K> keys) async {
    final directory = await _directory;
    if (directory == null) return const {};
    return {
      for (final key in keys)
        if (await _isIntact(key, pathIn(directory.path, _nameOf(key)))) key,
    };
  }

  Future<bool> _isIntact(K key, String path) async {
    final stat = await FileStat.stat(path);
    if (stat.type != FileSystemEntityType.file) return false;
    if (_hashed[_nameOf(key)] case (final version, final matched)
        when version == _versionOf(stat)) {
      return matched;
    }
    try {
      return _matches(key, _versionOf(stat), await _digestOfFile(path));
    } on FileSystemException catch (error) {
      _logger.warning('$_one could not be read', error);
      return false;
    }
  }

  bool _matches(K key, _FileVersion version, String? digest) {
    final matched = digest == _digestOf(key);
    if (!matched) _logger.warning('$_one does not match its name');
    _hashed[_nameOf(key)] = (version, matched);
    return matched;
  }

  /// Null as well for a file whose bytes no longer hash to its name.
  Future<Uint8List?> read(K key) async {
    final directory = await _directory;
    if (directory == null) return null;
    final path = pathIn(directory.path, _nameOf(key));
    try {
      final version = _versionOf(await FileStat.stat(path));
      final (bytes, digest) = await _readWithDigest(path);
      return bytes != null && _matches(key, version, digest) ? bytes : null;
    } on FileSystemException catch (error) {
      _logger.warning('$_one could not be read', error);
      return null;
    }
  }

  /// Renamed into place, so an engine never opens half of one.
  Future<bool> write(K key, Uint8List bytes) async {
    final directory = await _directory;
    if (directory == null) return false;
    final file = File(pathIn(directory.path, _nameOf(key)));
    final partial = File('${file.path}.partial');
    try {
      await directory.create(recursive: true);
      await partial.writeAsBytes(bytes, flush: true);
      await partial.rename(file.path);
      _hashed.remove(_nameOf(key));
      return true;
    } on FileSystemException catch (error) {
      _logger.warning('$_one was not stored', error);
      return false;
    }
  }

  /// Everything else goes, leftovers of an interrupted write too.
  Future<void> retain(Set<K> kept) async {
    final directory = await _directory;
    if (directory == null || !await directory.exists()) return;
    try {
      await for (final entry in directory.list()) {
        if (entry is! File) continue;
        final key = _keyOf(entry.uri.pathSegments.last);
        if (key != null && kept.contains(key)) continue;
        await entry.delete();
      }
    } on FileSystemException catch (error) {
      _logger.warning('$_all were not tidied', error);
    }
  }
}

/// The files written for something not stored yet, which no upkeep may drop.
/// Counted, as two writers may hold one file and let go of it apart.
final class ArrivingFiles<K extends Object> {
  final Map<K, int> _holds = {};

  Set<K> get keys => _holds.keys.toSet();

  void hold(Iterable<K> files) {
    for (final file in files) {
      _holds[file] = (_holds[file] ?? 0) + 1;
    }
  }

  void letGo(Iterable<K> files) {
    for (final file in files) {
      final left = (_holds[file] ?? 1) - 1;
      if (left == 0) {
        _holds.remove(file);
      } else {
        _holds[file] = left;
      }
    }
  }
}

typedef _FileVersion = (int size, DateTime modified);

_FileVersion _versionOf(FileStat stat) => (stat.size, stat.modified);

Future<String> _digestOfFile(String path) =>
    Isolate.run(() => sha256Hex(File(path).readAsBytesSync()));

/// Outside the class, so the isolate is sent the path alone.
Future<(Uint8List?, String?)> _readWithDigest(String path) => Isolate.run(() {
  final file = File(path);
  if (!file.existsSync()) return (null, null);
  final bytes = file.readAsBytesSync();
  return (bytes, sha256Hex(bytes));
});
