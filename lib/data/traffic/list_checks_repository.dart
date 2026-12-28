import '../../core/result.dart';
import '../../domain/traffic/held_update.dart';
import '../config/json_read.dart';
import '../storage/secure_store.dart';
import 'traffic_policy_codec.dart';

abstract final class _CheckKeys {
  static const String checks = 'Verqis/listChecks';

  static const String checkedAt = 'checkedAt';
  static const String skipped = 'skipped';
  static const String held = 'held';
  static const String set = 'set';
  static const String digest = 'digest';
  static const String since = 'since';
  static const String fetchedAt = 'fetchedAt';
}

/// What the checks of fetched lists remember, by the id of the category. Apart
/// from the policy, which holds only what was taken.
final class ListChecksRepository {
  const ListChecksRepository(this._store);

  final SecureStore _store;

  Future<Result<Map<String, ListCheck>>> load() async =>
      switch (await _store.load()) {
        Success(:final value) => Result.success(_read(value)),
        Failure(:final failure) => Result.failure(failure),
      };

  Future<Result<void>> save(Map<String, ListCheck> checks) => _store.save({
    _CheckKeys.checks: {
      for (final MapEntry(key: id, value: check) in checks.entries)
        id: _encode(check),
    },
  });

  static Map<String, ListCheck> _read(Map<String, Object?> document) {
    final stored = readObject(document, _CheckKeys.checks);
    return {for (final id in stored.keys) id: ?_decode(readObject(stored, id))};
  }

  static Map<String, Object?> _encode(ListCheck check) => {
    _CheckKeys.checkedAt: check.checkedAt.toIso8601String(),
    _CheckKeys.skipped: ?check.skipped,
    if (check.held case final held?)
      _CheckKeys.held: {
        _CheckKeys.set: encodeRuleListSet(held.set),
        _CheckKeys.digest: held.digest,
        _CheckKeys.since: held.since.toIso8601String(),
        _CheckKeys.fetchedAt: held.fetchedAt.toIso8601String(),
      },
  };

  /// A held set that does not read is fetched and checked again.
  static ListCheck? _decode(Map<String, Object?> json) {
    final checkedAt = _moment(json, _CheckKeys.checkedAt);
    if (checkedAt == null) return null;
    final stored = readObject(json, _CheckKeys.held);
    final held = _decodeHeld(stored);
    if (held == null && stored.isNotEmpty) return null;
    return ListCheck(
      checkedAt: checkedAt,
      held: held,
      skipped: readString(json, _CheckKeys.skipped),
    );
  }

  static HeldUpdate? _decodeHeld(Map<String, Object?> json) {
    final set = decodeRuleListSet(readObject(json, _CheckKeys.set));
    final digest = readString(json, _CheckKeys.digest);
    final since = _moment(json, _CheckKeys.since);
    final fetchedAt = _moment(json, _CheckKeys.fetchedAt);
    if (set == null || digest == null || since == null || fetchedAt == null) {
      return null;
    }
    return HeldUpdate(
      set: set,
      digest: digest,
      since: since,
      fetchedAt: fetchedAt,
    );
  }

  static DateTime? _moment(Map<String, Object?> json, String key) =>
      switch (readString(json, key)) {
        final text? => DateTime.tryParse(text),
        null => null,
      };
}
