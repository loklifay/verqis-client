/// A process of its own that adds an entry to the document named by its
/// argument, and stops between reading it and writing it until told to go on.
library;

import 'dart:io';

import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/storage/encrypted_file_store.dart';
import 'package:verqis_client/data/storage/secure_store.dart';

/// Printed once the document has been read and the lock on it is held.
const String documentHeld = 'held';

Future<void> main(List<String> arguments) async {
  final keys = _HoldingKeys(List.filled(32, 1));
  final result = await EncryptedFileStore(keys, File(arguments.single)).update((
    entries,
  ) {
    keys.holds = true;
    return {...entries, 'console': true};
  });
  exitCode = result is Success<Map<String, Object?>> ? 0 : 1;
}

/// A write reads the key again after the change is made, which is where this
/// one waits for a line on the standard input.
final class _HoldingKeys implements SecretKeyStore {
  _HoldingKeys(this._key);

  final List<int> _key;
  bool holds = false;

  @override
  Future<SecretKeyAnswer> read() async {
    if (holds) {
      stdout.writeln(documentHeld);
      await stdout.flush();
      await stdin.first;
    }
    return SecretKeyFound(_key);
  }

  @override
  Future<bool> write(List<int> key) async => false;

  @override
  Future<bool> delete() async => false;
}
