import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/cryptography.dart';

import '../../core/errors.dart';
import '../../core/file_paths.dart';
import '../../core/file_writes.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import 'secure_store.dart';

const AppLogger _logger = AppLogger('storage');

/// The whole document in one AES-GCM file, keyed from the keychain. The
/// original encrypts per value only because `QSettings` uses the registry.
final class EncryptedFileStore implements SecureStore {
  EncryptedFileStore(this._keys, this._file);

  static const int _formatVersion = 1;

  final SecretKeyStore _keys;
  final File _file;
  final AesGcm _algorithm = AesGcm.with256bits();

  @override
  Future<Result<Map<String, Object?>>> load() async {
    try {
      if (!await _file.exists()) return const Result.success({});

      switch (await _keys.read()) {
        case SecretKeyFound(:final bytes):
          return await _decrypted(bytes);
        case SecretKeyAbsent() || SecretKeyLost():
          _logger.error('The storage key is gone, the file will not open');
          return const Result.failure(
            StorageFailure(StorageFailureReason.lost),
          );
        case SecretKeyUnavailable(:final detail):
          _logger.error('The keychain did not answer, the file is left alone');
          return Result.failure(
            StorageFailure(
              StorageFailureReason.keychainUnavailable,
              detail: detail,
            ),
          );
      }
    } on SecretBoxAuthenticationError {
      _logger.error('Storage did not decrypt with the key from the keychain');
      return const Result.failure(
        StorageFailure(StorageFailureReason.unreadable),
      );
    } on FormatException catch (error) {
      _logger.error('Storage file is not readable', error);
      return const Result.failure(
        StorageFailure(StorageFailureReason.unreadable),
      );
    } on FileSystemException catch (error) {
      _logger.error('Storage file could not be opened', error);
      return Result.failure(
        StorageFailure(
          StorageFailureReason.unreadable,
          detail: systemCodeOf(error),
        ),
      );
    }
  }

  /// Apart from [load]: Dart 3.14's AOT register allocator crashes on a key
  /// assigned in a switch case and captured by the isolate's closure.
  Future<Result<Map<String, Object?>>> _decrypted(List<int> keyBytes) async {
    final text = await _file.readAsString();
    final opened = text.length < _apartFrom
        ? await _open(text, keyBytes)
        : await Isolate.run(() => _open(text, keyBytes));
    return opened == null
        ? const Result.failure(StorageFailure(StorageFailureReason.unreadable))
        : Result.success(opened);
  }

  @override
  Future<Result<void>> save(Map<String, Object?> entries) =>
      _inTurn(() => _save(entries));

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) => _inTurn(() async {
    switch (await load()) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        final next = change(value);
        if (next == null) return Result.success(value);
        return switch (await _save(next)) {
          Success() => Result.success(next),
          Failure(:final failure) => Result.failure(failure),
        };
    }
  });

  /// Queued in this process and locked on disk: the window and the console
  /// binary each hold their own instance of the same document.
  Future<Result<T>> _inTurn<T>(Future<Result<T>> Function() write) async {
    try {
      return await _inTurnOf(_file, write);
    } on FileSystemException catch (error) {
      _logger.error('Storage file could not be locked', error);
      return Result<T>.failure(
        const StorageFailure(StorageFailureReason.writeFailed),
      );
    }
  }

  /// [body] runs with no write of [documents] under way, in this process or
  /// another, and none begins before it ends. A write that read the key
  /// before a reset would land after it, sealed with a deleted key.
  static Future<T> holding<T>(
    List<File> documents,
    Future<T> Function() body,
  ) => switch (documents) {
    [] => body(),
    [final first, ...final rest] => _inTurnOf(first, () => holding(rest, body)),
  };

  Future<Result<void>> _save(Map<String, Object?> entries) async {
    try {
      final List<int> keyBytes;
      switch (await _keys.read()) {
        case SecretKeyFound(:final bytes):
          keyBytes = bytes;
        case SecretKeyAbsent() || SecretKeyLost():
          final created = await _sharedKey();
          if (created == null) {
            return const Result.failure(
              StorageFailure(StorageFailureReason.writeFailed),
            );
          }
          keyBytes = created;
        // A new key would orphan every document the held one encrypted.
        case SecretKeyUnavailable():
          _logger.error('The keychain did not answer, the key it holds stays');
          return const Result.failure(
            StorageFailure(StorageFailureReason.writeFailed),
          );
      }
      await _write(entries, keyBytes);
      return const Result.success(null);
    } on FileSystemException catch (error) {
      _logger.error('Storage file could not be written', error);
      return const Result.failure(
        StorageFailure(StorageFailureReason.writeFailed),
      );
    }
  }

  /// Apart from [_save] for the reason [_decrypted] is apart from [load].
  Future<void> _write(Map<String, Object?> entries, List<int> keyBytes) async {
    final clear = utf8.encode(jsonEncode(entries));
    final envelope = clear.length < _apartFrom
        ? await _seal(clear, keyBytes)
        : await Isolate.run(() => _seal(clear, keyBytes));

    await _file.parent.create(recursive: true);
    final temporary = File('${_file.path}.tmp');
    await temporary.writeAsString(envelope, flush: true);
    await temporary.rename(_file.path);
  }

  /// Every document of the directory shares the key, so two first writes must
  /// not each mint one: the later would orphan the earlier document. Null when
  /// the keychain would not keep the key or did not answer.
  Future<List<int>?> _sharedKey() => _inTurnOf(
    File(pathIn(_file.parent.path, _keyLockName)),
    () async {
      switch (await _keys.read()) {
        case SecretKeyFound(:final bytes):
          return bytes;
        case SecretKeyAbsent() || SecretKeyLost():
          return _createKey();
        case SecretKeyUnavailable():
          _logger.error('The keychain did not answer, the key it holds stays');
          return null;
      }
    },
  );

  /// The file lock is per process on POSIX, so this process queues its own.
  static final Map<String, Future<void>> _turns = {};

  static Future<T> _inTurnOf<T>(File file, Future<T> Function() body) {
    final result = (_turns[file.path] ?? Future<void>.value()).then(
      (_) => underFileLock(file, body),
    );
    _turns[file.path] = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<List<int>?> _createKey() async {
    final key = await _algorithm.newSecretKey();
    final bytes = await key.extractBytes();
    return await _keys.write(bytes) ? bytes : null;
  }

  /// Null for an envelope or a document that is not one.
  static Future<Map<String, Object?>?> _open(
    String text,
    List<int> keyBytes,
  ) async {
    final envelope = jsonDecode(text);
    if (envelope is! Map<String, Object?>) return null;
    final clear = await AesGcm.with256bits().decrypt(
      SecretBox(
        base64.decode(_field(envelope, _cipherTextField)),
        nonce: base64.decode(_field(envelope, _nonceField)),
        mac: Mac(base64.decode(_field(envelope, _macField))),
      ),
      secretKey: SecretKey(keyBytes),
    );
    final entries = jsonDecode(utf8.decode(clear));
    return entries is Map<String, Object?> ? entries : null;
  }

  static Future<String> _seal(List<int> clear, List<int> keyBytes) async {
    final algorithm = AesGcm.with256bits();
    final box = await algorithm.encrypt(
      clear,
      secretKey: SecretKey(keyBytes),
      nonce: algorithm.newNonce(),
    );
    return jsonEncode({
      _versionField: _formatVersion,
      _nonceField: base64.encode(box.nonce),
      _cipherTextField: base64.encode(box.cipherText),
      _macField: base64.encode(box.mac.bytes),
    });
  }

  static String _field(Map<String, Object?> envelope, String name) {
    final value = envelope[name];
    if (value is String) return value;
    throw FormatException('Storage envelope has no $name');
  }
}

/// The cipher is pure Dart, tens of milliseconds a megabyte on a desktop and
/// several times that on a phone: a document past this is opened and sealed
/// on another isolate.
const int _apartFrom = 64 * 1024;

const String _keyLockName = 'verqis_storage_key';

const String _versionField = 'v';
const String _nonceField = 'nonce';
const String _cipherTextField = 'data';
const String _macField = 'mac';
