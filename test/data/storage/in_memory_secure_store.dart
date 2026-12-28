import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/storage/secure_store.dart';

/// Storage without a disk or keychain. Values go through JSON as the real ones do.
final class InMemorySecureStore implements SecureStore {
  InMemorySecureStore({Map<String, Object?>? entries, this.loadFailure})
    : _entries = entries == null ? '{}' : jsonEncode(entries);

  String _entries;
  AppFailure? loadFailure;
  AppFailure? saveFailure;

  /// What a write waits for, so others are begun meanwhile.
  Future<void>? writesHeldBy;
  int saves = 0;

  @override
  Future<Result<Map<String, Object?>>> load() async {
    final failure = loadFailure;
    if (failure != null) return Result.failure(failure);
    final decoded = jsonDecode(_entries);
    return Result.success(decoded as Map<String, Object?>);
  }

  @override
  Future<Result<void>> save(Map<String, Object?> entries) async {
    saves++;
    if (writesHeldBy case final held?) await held;
    final failure = saveFailure;
    if (failure != null) return Result.failure(failure);
    _entries = jsonEncode(entries);
    return const Result.success(null);
  }

  /// Without a suspension between the read and the write, so no other update
  /// falls between them, as the real store's lock makes it.
  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) async {
    if (writesHeldBy case final held?) await held;
    final failure = loadFailure;
    if (failure != null) return Result.failure(failure);
    final stored = jsonDecode(_entries) as Map<String, Object?>;
    final next = change(stored);
    if (next == null) return Result.success(stored);
    saves++;
    final refusal = saveFailure;
    if (refusal != null) return Result.failure(refusal);
    _entries = jsonEncode(next);
    return Result.success(next);
  }
}

/// The keychain half: [answer] is what the platform gives back.
final class InMemorySecretKeyStore implements SecretKeyStore {
  InMemorySecretKeyStore([List<int>? key]) {
    this.key = key;
  }

  SecretKeyAnswer answer = const SecretKeyAbsent();

  /// False for a keychain that refuses what it is handed.
  bool keeps = true;

  List<int>? get key => switch (answer) {
    SecretKeyFound(:final bytes) => bytes,
    SecretKeyAbsent() || SecretKeyUnavailable() || SecretKeyLost() => null,
  };

  set key(List<int>? value) =>
      answer = value == null ? const SecretKeyAbsent() : SecretKeyFound(value);

  @override
  Future<SecretKeyAnswer> read() async => answer;

  @override
  Future<bool> write(List<int> value) async {
    if (!keeps) return false;
    key = value;
    return true;
  }

  @override
  Future<bool> delete() async {
    if (!keeps) return false;
    key = null;
    return true;
  }
}
