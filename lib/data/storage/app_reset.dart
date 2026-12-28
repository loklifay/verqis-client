import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/logging/app_logger.dart';
import 'encrypted_file_store.dart';
import 'secure_store.dart';

const AppLogger _logger = AppLogger('storage');

/// The key goes last: a leftover file without it is unreadable ciphertext.
final class AppReset {
  const AppReset({
    required this.documents,
    required this.secretKey,
    required this.preferences,
    this.files = const [],
  });

  /// The encrypted ones, wiped with none of their writes under way.
  final List<File> documents;

  final List<File> files;
  final SecretKeyStore secretKey;
  final SharedPreferencesWithCache preferences;

  /// False when something stayed behind. Running it again removes the rest.
  Future<bool> run() async {
    try {
      return await EncryptedFileStore.holding(documents, _wipe);
    } on FileSystemException catch (error, stackTrace) {
      _logger.warning('Could not lock the documents', error, stackTrace);
      return false;
    }
  }

  Future<bool> _wipe() async {
    var complete = true;
    for (final file in [...documents, ...files]) {
      try {
        if (file.existsSync()) await file.delete();
      } on FileSystemException catch (error, stackTrace) {
        _logger.warning('Could not delete ${file.path}', error, stackTrace);
        complete = false;
      }
    }

    try {
      await preferences.clear();
    } on Exception catch (error, stackTrace) {
      _logger.warning('Could not clear the preferences', error, stackTrace);
      complete = false;
    }

    return await secretKey.delete() && complete;
  }
}
