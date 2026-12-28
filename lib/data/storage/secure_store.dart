import 'dart:io';

import '../../core/result.dart';

/// The original's `SecureQSettings` names, so its backup maps one to one.
abstract final class StorageKeys {
  static const String serversList = 'Servers/serversList';
  static const String defaultServerId = 'Servers/defaultServerId';

  /// Groups and the order of the list, not the original's.
  static const String serversCatalog = 'Servers/catalog';

  /// The owners whose provider rule set is on, not the original's either.
  static const String ruleSetsOn = 'Servers/ruleSetsOn';
  static const String knownHosts = 'Ssh/knownHosts';
}

/// Encrypted at rest, read and written whole.
abstract interface class SecureStore {
  Future<Result<Map<String, Object?>>> load();

  Future<Result<void>> save(Map<String, Object?> entries);

  /// Reads, changes and writes in one turn, with no other writer between, in
  /// this process or another. A change answering null writes nothing.
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  );
}

/// [SecureStore.update] for a store whose only writer is this isolate, so
/// nothing falls between the read and the write.
Future<Result<Map<String, Object?>>> updateBySaving(
  SecureStore store,
  Map<String, Object?>? Function(Map<String, Object?> entries) change,
) async {
  final Map<String, Object?> stored;
  switch (await store.load()) {
    case Success(:final value):
      stored = value;
    case Failure(:final failure):
      return Result.failure(failure);
  }
  final changed = change(stored);
  if (changed == null) return Result.success(stored);
  if (await store.save(changed) case Failure(:final failure)) {
    return Result.failure(failure);
  }
  return Result.success(changed);
}

/// The key in the platform keychain, the counterpart of `qtkeychain`.
abstract interface class SecretKeyStore {
  Future<SecretKeyAnswer> read();

  /// False when the keychain refused the key, since a document encrypted with
  /// it would be unreadable from the next run on.
  Future<bool> write(List<int> key);

  /// Makes every file it encrypted unreadable for good. Only the reset uses it.
  /// False when the key may still be there.
  Future<bool> delete();
}

/// «Holds nothing» and «did not answer» are kept apart: minting a new key over
/// a silent locked keychain would orphan every document.
sealed class SecretKeyAnswer {
  const SecretKeyAnswer();
}

final class SecretKeyFound extends SecretKeyAnswer {
  const SecretKeyFound(this.bytes);

  final List<int> bytes;
}

/// A first run, or a reset.
final class SecretKeyAbsent extends SecretKeyAnswer {
  const SecretKeyAbsent();
}

/// A locked keystore, no Secret Service, a DPAPI blob of another profile. The
/// key may be intact, so nothing may replace it.
final class SecretKeyUnavailable extends SecretKeyAnswer {
  const SecretKeyUnavailable({this.detail});

  /// As [StorageFailure.detail].
  final String? detail;
}

/// The system's error number alone: the message names the path, and with it
/// the user's profile.
String? systemCodeOf(FileSystemException error) => switch (error.osError) {
  OSError(:final errorCode) => 'OS $errorCode',
  null => null,
};

/// Gone from an answering keychain while its documents remain.
final class SecretKeyLost extends SecretKeyAnswer {
  const SecretKeyLost();
}
