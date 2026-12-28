import 'package:flutter/foundation.dart';

import '../../core/result.dart';
import '../config/json_read.dart';
import '../storage/secure_store.dart';

enum LocalCopyReason {
  serverDeleted,
  restoreReplaced,
  beforeReset,
  subscriptionTrimmed,
}

/// Taken right before something irreversible. Never leaves the device.
@immutable
final class LocalCopy {
  const LocalCopy({
    required this.takenAt,
    required this.reason,
    required this.entries,
    this.subject,
  });

  final DateTime takenAt;
  final LocalCopyReason reason;

  /// The deleted server's name, or the subscription's.
  final String? subject;

  final Map<String, Object?> entries;
}

/// Newest first, under the storage key: nobody is there to type a passphrase.
final class LocalCopies {
  LocalCopies(this._store);

  static const int kept = 5;

  /// Null on a host that keeps no files.
  final SecureStore? _store;

  Future<Result<List<LocalCopy>>> read() async {
    final store = _store;
    if (store == null) return const Result.success([]);
    return switch (await store.load()) {
      Success(:final value) => Result.success(_copiesIn(value)),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  Future<Result<void>> add(LocalCopy copy) =>
      _edit((copies) => [copy, ...copies]);

  /// One write for all of [removed], matched by the moment each was taken,
  /// which is distinct per copy.
  Future<Result<void>> remove(Iterable<LocalCopy> removed) {
    final moments = {for (final copy in removed) copy.takenAt};
    return _edit(
      (copies) => copies.where((kept) => !moments.contains(kept.takenAt)),
    );
  }

  /// [removed] back among the copies by when each was taken, one still there
  /// is not doubled.
  Future<Result<void>> putBack(Iterable<LocalCopy> removed) => _edit(
    (copies) => {
      for (final copy in [...copies, ...removed]) copy.takenAt: copy,
    }.values.toList()..sort((a, b) => b.takenAt.compareTo(a.takenAt)),
  );

  /// Read, changed and written in one turn of the store: an edit made between
  /// a separate read and write would be written over.
  Future<Result<void>> _edit(
    Iterable<LocalCopy> Function(List<LocalCopy> copies) change,
  ) async {
    final store = _store;
    if (store == null) return const Result.success(null);
    return switch (await store.update(
      (value) => {
        _copiesKey: [
          for (final copy in change(_copiesIn(value)).take(kept)) _encode(copy),
        ],
      },
    )) {
      Success() => const Result.success(null),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  static List<LocalCopy> _copiesIn(Map<String, Object?> document) => [
    for (final json in readObjectList(document, _copiesKey))
      if (_decode(json) case final LocalCopy copy) copy,
  ];

  static Map<String, Object?> _encode(LocalCopy copy) => {
    _takenAtKey: copy.takenAt.toUtc().toIso8601String(),
    _reasonKey: copy.reason.name,
    _subjectKey: ?copy.subject,
    _entriesKey: copy.entries,
  };

  static LocalCopy? _decode(Map<String, Object?> json) {
    final takenAt = DateTime.tryParse(readString(json, _takenAtKey) ?? '');
    final reason = LocalCopyReason.values
        .asNameMap()[readString(json, _reasonKey)];
    if (takenAt == null || reason == null) return null;
    return LocalCopy(
      takenAt: takenAt,
      reason: reason,
      subject: readString(json, _subjectKey),
      entries: readObject(json, _entriesKey),
    );
  }
}

const String _copiesKey = 'copies';
const String _takenAtKey = 'takenAt';
const String _reasonKey = 'reason';
const String _subjectKey = 'subject';
const String _entriesKey = 'entries';
