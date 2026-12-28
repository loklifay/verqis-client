import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/traffic/held_update.dart';

part 'list_checks_providers.g.dart';

const AppLogger _logger = AppLogger('rules');

/// Empty, and told apart from a stored empty document by identity: while it is
/// unread no list file is known to be unused.
final Map<String, ListCheck> unreadListChecks = {};

/// The updates of fetched lists held back by the control routes and the sets
/// already refused, by the id of the category.
@Riverpod(keepAlive: true)
class ListChecksController extends _$ListChecksController {
  /// One change at a time, or the later of two would drop the earlier.
  Future<void> _edits = Future<void>.value();

  @override
  Future<Map<String, ListCheck>> build() async {
    final repository = await ref.watch(listChecksRepositoryProvider.future);
    switch (await repository.load()) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.failure('The held list updates did not read', failure);
        return unreadListChecks;
    }
  }

  Future<HeldUpdate?> heldOf(String groupId) async =>
      (state.value ?? await future)[groupId]?.held;

  Future<String?> skippedOf(String groupId) async =>
      (state.value ?? await future)[groupId]?.skipped;

  /// A set held in place of another keeps the moment the waiting began.
  Future<Result<void>> hold(
    String groupId,
    RuleListSet set,
    String digest,
    DateTime now,
  ) => _update(
    (checks) => {
      ...checks,
      groupId: ListCheck(
        checkedAt: now,
        held: HeldUpdate(
          set: set,
          digest: digest,
          since: checks[groupId]?.held?.since ?? now,
          fetchedAt: now,
        ),
      ),
    },
  );

  /// What arrived cannot be taken. The update held and the one skipped stay.
  Future<Result<void>> refuse(String groupId, DateTime now) => _update(
    (checks) => {
      ...checks,
      groupId: ListCheck(
        checkedAt: now,
        held: checks[groupId]?.held,
        skipped: checks[groupId]?.skipped,
      ),
    },
  );

  /// The skipped set came again and stays skipped.
  Future<Result<void>> passOver(String groupId, DateTime now) => _update(
    (checks) => {
      ...checks,
      groupId: ListCheck(checkedAt: now, skipped: checks[groupId]?.skipped),
    },
  );

  /// Keeps the list in force and does not offer the update [shown] again. False
  /// when another is held in its place meanwhile, which stays.
  Future<Result<bool>> skip(String groupId, HeldUpdate shown) async {
    var skipped = false;
    final stored = await _update((checks) {
      final check = checks[groupId];
      if (check == null || check.held?.digest != shown.digest) return checks;
      skipped = true;
      return {
        ...checks,
        groupId: ListCheck(checkedAt: check.checkedAt, skipped: shown.digest),
      };
    });
    return switch (stored) {
      Success() => Result.success(skipped),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  Future<Result<void>> forget(String groupId) => _update(
    (checks) =>
        checks.containsKey(groupId) ? ({...checks}..remove(groupId)) : checks,
  );

  /// Drops what belongs to categories other than [groupIds].
  Future<Result<void>> retain(Set<String> groupIds) => _update(
    (checks) => checks.keys.every(groupIds.contains)
        ? checks
        : {
            for (final MapEntry(:key, :value) in checks.entries)
              if (groupIds.contains(key)) key: value,
          },
  );

  Future<Result<void>> _update(
    Map<String, ListCheck> Function(Map<String, ListCheck> checks) change,
  ) {
    final result = _edits.then((_) => _apply(change));
    _edits = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Result<void>> _apply(
    Map<String, ListCheck> Function(Map<String, ListCheck> checks) change,
  ) async {
    final current = state.value ?? await future;
    final changed = change(current);
    if (identical(changed, current)) return const Result.success(null);
    if (identical(current, unreadListChecks)) {
      return const Result.failure(
        StorageFailure(StorageFailureReason.unreadable),
      );
    }
    final repository = await ref.read(listChecksRepositoryProvider.future);
    final saved = await repository.save(changed);
    if (saved is Success<void> && ref.mounted) state = AsyncData(changed);
    return saved;
  }
}
