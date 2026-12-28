import 'package:meta/meta.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/storage/servers_repository.dart';
import '../../data/storage/storage_providers.dart';
import '../../data/subscription/provider_rules_codec.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'provider_geo_tables_providers.dart';
import 'servers_providers.dart';

part 'provider_rules_providers.g.dart';

const AppLogger _logger = AppLogger('subscription');

/// What [ProviderRulesController] holds: [unreadable] when the accepted sets
/// could not be read, and none of them is then known.
@immutable
final class ProviderRules {
  const ProviderRules(this.states, {this.unreadable});

  final Map<String, ProviderRulesState> states;
  final AppFailure? unreadable;

  ProviderRulesState? operator [](String key) => states[key];

  Iterable<ProviderRulesState> get values => states.values;
}

/// The rule sets of the subscriptions and of the servers keys came from, keyed
/// by [RuleSetOwner.key]. Nothing a provider or an owner sends acts before the
/// person accepts that version. The servers document marks which sets are on.
@Riverpod(keepAlive: true)
class ProviderRulesController extends _$ProviderRulesController {
  /// An unreadable store is never written over: the accepted sets are in it.
  AppFailure? _unreadable;

  @override
  Future<ProviderRules> build() async {
    final tables = ref.read(providerGeoTablesControllerProvider.notifier);
    final repository = await ref.watch(providerRulesRepositoryProvider.future);
    switch (await repository.load()) {
      case Success(:final value):
        _unreadable = null;
        tables.stored(value.values);
        if (await _mark((_) => ownersWithSetOn(value)) case Failure(
          :final failure,
        )) {
          _logger.failure('Could not mark the provider rule sets on', failure);
        }
        return ProviderRules(value);
      case Failure(:final failure):
        _unreadable = failure;
        tables.stored(null);
        _logger.failure('Could not read the provider rule sets', failure);
        return ProviderRules(const {}, unreadable: failure);
    }
  }

  /// While the sets cannot be read, lets a session on [serverId] go without
  /// its owners' sets. A reading that succeeds marks them again.
  Future<Result<void>> goWithout(String serverId) => _mark(
    (marked) => marked.difference(
      ruleSetOwnersOf(
        serverId,
        groupId: ref
            .read(serversControllerProvider)
            .value
            ?.catalog
            .groupOf(serverId)
            ?.id,
      ),
    ),
  );

  /// The list shown already marked as asked writes nothing, so an edit of a
  /// set that stays as it was does not read the servers document again.
  Future<Result<void>> _mark(
    Set<String> Function(Set<String> marked) change,
  ) async {
    ServersSnapshot marked(ServersSnapshot snapshot) =>
        snapshot.withOwnersWithSetOn(change(snapshot.ownersWithSetOn));
    final shown = ref.read(serversControllerProvider).value;
    if (shown != null && shown.storageFailure == null) {
      final snapshot = shown.snapshot;
      if (identical(marked(snapshot), snapshot)) {
        return const Result.success(null);
      }
    }
    return ref.read(serversControllerProvider.notifier).change(marked);
  }

  /// Edits one at a time: the state is published only once stored, and an
  /// edit begun meanwhile would otherwise read it without the one before.
  Future<void> _edits = Future.value();

  /// A version the provider offers: the accepted one again settles nothing
  /// to ask, one already waiting keeps its answer, a new one waits once its
  /// tables have arrived. [automatic] heeds [ProviderRulesState.holdsBack].
  Future<void> offer(
    String key,
    ProviderRulesRead read, {
    bool automatic = false,
  }) async {
    final set = read.set;
    if (set == null) {
      await _refused(key, read.refusal);
      return;
    }
    final known = await _current(key);
    if (_settledBy(known, set) != null) {
      await _edit(key, (current) => _settledBy(current, set));
      return;
    }
    if (automatic &&
        known.refused != null &&
        known.holdsBack(await providerRuleSetVersion(set), DateTime.now())) {
      return;
    }

    final tables = ref.read(providerGeoTablesControllerProvider.notifier);
    final prepared = await tables.prepare(set);
    try {
      final whole = prepared.set;
      if (whole == null) {
        await _refused(key, prepared.refusal, of: set);
        return;
      }
      await _edit(
        key,
        (current) => current.copyWith(
          received: whole,
          declined: false,
          clearRefusal: true,
        ),
      );
    } finally {
      tables.settled(prepared.set);
    }
  }

  static ProviderRulesState? _settledBy(
    ProviderRulesState current,
    ProviderRuleSet set,
  ) {
    final accepted = current.accepted;
    final received = current.received;
    return switch (()) {
      _ when accepted != null && accepted.sameRulesAs(set) => current.copyWith(
        accepted: accepted.copyWith(ignored: set.ignored).fetchedAs(set),
        clearReceived: true,
        declined: false,
        clearRefusal: true,
      ),
      _ when received != null && received.sameRulesAs(set) => current.copyWith(
        received: received.fetchedAs(set),
        clearRefusal: true,
      ),
      _ when accepted == null && set.rules.isEmpty => current.copyWith(
        clearReceived: true,
        declined: false,
        clearRefusal: true,
      ),
      _ => null,
    };
  }

  /// [of] is the set whose tables were asked for.
  Future<void> _refused(
    String key,
    ProviderRulesRefusal? refusal, {
    ProviderRuleSet? of,
  }) async {
    _logger.warning('A provider rule set was refused: ${refusal?.reason.name}');
    final refused = of != null && (refusal?.reason.isOfTable ?? false)
        ? (version: await providerRuleSetVersion(of), at: DateTime.now())
        : null;
    await _edit(
      key,
      (current) => current.copyWith(refusal: refusal, refused: refused),
    );
  }

  /// Acts only once stored, a failure leaves the version waiting. False when
  /// the version waiting is no longer [shown], which waits for its own answer.
  Future<Result<bool>> accept(String key, ProviderRuleSet shown) => _answer(
    key,
    shown,
    (current, received) => current.copyWith(
      accepted: received,
      clearReceived: true,
      declined: false,
    ),
  );

  /// Holds until a different version arrives. False as [accept] answers.
  Future<Result<bool>> decline(String key, ProviderRuleSet shown) => _answer(
    key,
    shown,
    (current, _) => current.copyWith(declined: true),
    waiting: true,
  );

  Future<Result<bool>> _answer(
    String key,
    ProviderRuleSet shown,
    ProviderRulesState Function(
      ProviderRulesState current,
      ProviderRuleSet received,
    )
    answer, {
    bool waiting = false,
  }) async {
    var answered = true;
    final stored = await _edit(key, (current) {
      final received = current.received;
      if (received == null) return null;
      if (!received.sameVersionAs(shown)) {
        answered = false;
        return null;
      }
      return answer(current, received);
    }, waiting: waiting);
    return switch (stored) {
      Success() => Result.success(answered),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  Future<Result<void>> setEnabled(String key, {required bool enabled}) =>
      _edit(key, (current) => current.copyWith(enabled: enabled));

  Future<ProviderRulesState> _current(String key) async =>
      (await future)[key] ?? ProviderRulesState.none;

  /// [change] answers null when there is nothing to store. With [waiting] the
  /// waiting sets are stored too.
  Future<Result<void>> _edit(
    String key,
    ProviderRulesState? Function(ProviderRulesState current) change, {
    bool waiting = false,
  }) => _queued(
    () => _write((owners, known) {
      // Removed while its set was fetched or read.
      if (!owners.contains(key)) return null;
      final next = change(known[key] ?? ProviderRulesState.none);
      return next == null ? null : {...known, key: next};
    }, waiting: waiting),
  );

  /// Drops the sets whose owners have left the servers document, answering
  /// them for [putBack].
  Future<Result<Map<String, ProviderRulesState>>> forgetOwnerless() async {
    var gone = const <String, ProviderRulesState>{};
    final written = await _queued(
      () => _write((owners, known) {
        gone = {
          for (final MapEntry(key: id, value: state) in known.entries)
            if (!owners.contains(id)) id: state,
        };
        return gone.isEmpty ? null : known;
      }),
    );
    return switch (written) {
      Success() => Result.success(gone),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  /// Undoes [forgetOwnerless] once the owners are back. A set stored for an
  /// owner meanwhile stays.
  Future<Result<void>> putBack(Map<String, ProviderRulesState> states) =>
      states.isEmpty
      ? Future.value(const Result.success(null))
      : _queued(() => _write((_, known) => {...states, ...known}));

  Future<Result<void>> _queued(Future<Result<void>> Function() write) {
    final edited = _edits.then((_) => write());
    _edits = edited.then((_) {}, onError: (_) {});
    return edited;
  }

  /// [change] gets every stored set and answers the next ones, or null when
  /// there is nothing to store. Sets of owners gone are never stored.
  Future<Result<void>> _write(
    Map<String, ProviderRulesState>? Function(
      Set<String> owners,
      Map<String, ProviderRulesState> known,
    )
    change, {
    bool waiting = false,
  }) async {
    if (_unreadable case final AppFailure failure) {
      return Result.failure(failure);
    }
    final servers = await ref.read(serversControllerProvider.future);
    final owners = {
      for (final group in servers.catalog.groups)
        SubscriptionRuleSet(group.id).key,
      for (final server in servers.servers) ServerRuleSet(server.id).key,
    };
    final next = change(owners, (await future).states);
    if (next == null) return const Result.success(null);
    final states = {
      for (final MapEntry(key: id, value: state) in next.entries)
        if (owners.contains(id)) id: state,
    };
    final on = ownersWithSetOn(states);
    if (await _mark((marked) => {...marked, ...on}) case Failure(
      :final failure,
    )) {
      _logger.failure('Could not mark the provider rule sets on', failure);
      return Result.failure(failure);
    }
    final written = await (await ref.read(
      providerRulesRepositoryProvider.future,
    )).save(states, waiting: waiting);
    switch (written) {
      case Failure(:final failure):
        _logger.failure('Could not store the provider rule sets', failure);
      case Success():
        state = AsyncData(ProviderRules(states));
        ref
            .read(providerGeoTablesControllerProvider.notifier)
            .stored(states.values);
        if (await _mark((_) => on) case Failure(:final failure)) {
          _logger.failure('Could not unmark the provider rule sets', failure);
        }
    }
    return written;
  }
}

/// The rules a session on [serverId] is under, as [ruleSetsOfSession]
/// answers. A store that failed to open counts as unreadable.
@Riverpod(keepAlive: true)
Result<List<TrafficRule>> ruleSetsOfServer(Ref ref, String? serverId) {
  if (serverId == null) return const Result.success([]);
  final snapshot = ref.watch(serversControllerProvider).value?.snapshot;
  final read = ref.watch(providerRulesControllerProvider);
  final rules = read.value;
  return ruleSetsOfSession(
    rules?.unreadable == null ? rules?.states : null,
    marked: snapshot?.ownersWithSetOn ?? const {},
    serverId: serverId,
    groupId: snapshot?.catalog.groupOf(serverId)?.id,
    reading: rules == null && !read.hasError,
  );
}
