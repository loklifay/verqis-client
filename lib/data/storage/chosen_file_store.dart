import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/file_paths.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import 'secure_store.dart';
import 'platform_storage.dart';

const AppLogger _logger = AppLogger('storage');

const String interfaceFontFileName = 'interface.font';
const String wallpaperFileName = 'wallpaper.png';

/// Every file a screen keeps. Resetting the settings takes them with the keys
/// that name them.
const List<String> chosenFileNames = [interfaceFontFileName, wallpaperFileName];

/// Where a backup carries the chosen files.
const String wallpaperBackupKey = 'Verqis/wallpaper';
const String interfaceFontBackupKey = 'Verqis/interfaceFont';
const List<String> lookFileKeys = [wallpaperBackupKey, interfaceFontBackupKey];

/// One file chosen on a screen and kept by the app, such as the interface
/// font. Behind a seam because real file system calls never settle under a
/// widget test's clock.
abstract interface class ChosenFileStore {
  /// Null when there is none or it cannot be read.
  Future<Uint8List?> read();

  Future<Result<void>> write(Uint8List bytes);

  Future<void> delete();
}

final class SupportFileStore implements ChosenFileStore {
  const SupportFileStore(
    this.fileName, {
    @visibleForTesting this._directory = platformSupportDirectoryOrNone,
  });

  final String fileName;
  final Future<Directory?> Function() _directory;

  Future<File?> _file() async {
    final directory = await _directory();
    return directory == null ? null : File(pathIn(directory.path, fileName));
  }

  @override
  Future<Uint8List?> read() async {
    final file = await _file();
    if (file == null) return null;
    try {
      return await file.readAsBytes();
    } on FileSystemException catch (error) {
      _logger.warning('$fileName could not be read', error);
      return null;
    }
  }

  @override
  Future<Result<void>> write(Uint8List bytes) async {
    final file = await _file();
    if (file == null) {
      return const Result.failure(
        StorageFailure(StorageFailureReason.writeFailed),
      );
    }
    final staged = File('${file.path}.$pid.part');
    try {
      await staged.writeAsBytes(bytes, flush: true);
      await staged.rename(file.path);
      return const Result.success(null);
    } on FileSystemException catch (error) {
      _logger.warning('$fileName could not be stored', error);
      await _discard(staged);
      return const Result.failure(
        StorageFailure(StorageFailureReason.writeFailed),
      );
    }
  }

  Future<void> _discard(File staged) async {
    try {
      if (await staged.exists()) await staged.delete();
    } on FileSystemException catch (error) {
      _logger.warning('A staged $fileName was left behind', error);
    }
  }

  @override
  Future<void> delete() async {
    final file = await _file();
    if (file == null) return;
    try {
      await file.delete();
    } on PathNotFoundException {
      return;
    } on FileSystemException catch (error) {
      _logger.warning('$fileName could not be removed', error);
    }
  }
}

/// Chosen files, read and written by a backup as entries of a document, each
/// file under its own key in Base64.
final class ChosenFilesStore implements SecureStore {
  const ChosenFilesStore(this.files);

  final Map<String, ChosenFileStore> files;

  @override
  Future<Result<Map<String, Object?>>> load() async => Result.success({
    for (final MapEntry(key: entry, value: store) in files.entries)
      if (await store.read() case final bytes?) entry: base64Encode(bytes),
  });

  /// Writes the files [entries] holds and leaves the others: a backup with
  /// no wallpaper does not take the one here away.
  @override
  Future<Result<void>> save(Map<String, Object?> entries) async {
    for (final MapEntry(key: entry, value: store) in files.entries) {
      if (entries[entry] case final String encoded) {
        final Uint8List bytes;
        try {
          bytes = base64Decode(encoded);
        } on FormatException catch (error) {
          _logger.warning('$entry in a backup is not Base64', error);
          continue;
        }
        if (await store.write(bytes) case Failure(:final failure)) {
          return Result.failure(failure);
        }
      }
    }
    return const Result.success(null);
  }

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) => updateBySaving(this, change);
}
