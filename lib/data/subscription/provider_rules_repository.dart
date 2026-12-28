import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../domain/traffic/provider_rules.dart';
import '../config/json_read.dart';
import '../storage/secure_store.dart';
import 'provider_rules_codec.dart';

const AppLogger _logger = AppLogger('subscription');

/// Keyed by subscription group id in both documents.
abstract final class ProviderRulesKeys {
  static const String accepted = 'ProviderRules/accepted';
  static const String received = 'ProviderRules/received';
}

/// Two documents: what was accepted goes into a backup, a version still
/// waiting for the person is fetched again instead.
final class ProviderRulesRepository {
  const ProviderRulesRepository({
    required this.accepted,
    required this.received,
  });

  final SecureStore accepted;
  final SecureStore received;

  /// Fails only on the accepted sets: a session without a block it was under
  /// is worse than none, while a waiting version is fetched again.
  Future<Result<Map<String, ProviderRulesState>>> load() async {
    final Map<String, Object?> kept;
    switch (await accepted.load()) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        kept = readObject(value, ProviderRulesKeys.accepted);
    }
    final Map<String, Object?> waiting;
    switch (await received.load()) {
      case Failure(:final failure):
        _logger.failure('Could not read the waiting rule sets', failure);
        waiting = const {};
      case Success(:final value):
        waiting = readObject(value, ProviderRulesKeys.received);
    }
    return Result.success({
      for (final id in {...kept.keys, ...waiting.keys})
        id: _settled(
          decodeProviderRulesState(
            accepted: readObject(kept, id),
            received: readObject(waiting, id),
          ),
        ),
    });
  }

  /// Fails when the accepted sets were not stored, as [load] reads, and with
  /// [waiting] also when the waiting ones were not: an answer kept in them
  /// alone would otherwise come back after a restart.
  Future<Result<void>> save(
    Map<String, ProviderRulesState> states, {
    bool waiting = false,
  }) async {
    final saved = await accepted.save({
      ProviderRulesKeys.accepted: {
        for (final MapEntry(key: id, value: state) in states.entries)
          if (state.accepted != null || !state.enabled)
            id: encodeAcceptedProviderRules(state),
      },
    });
    if (saved case Failure()) return saved;
    final stored = await received.save({
      ProviderRulesKeys.received: {
        for (final MapEntry(key: id, value: state) in states.entries)
          if (encodeReceivedProviderRules(state)
              case final Map<String, Object?> entry when entry.isNotEmpty)
            id: entry,
      },
    });
    if (stored case Failure(:final failure)) {
      _logger.failure('Could not store the waiting rule sets', failure);
      if (waiting) return stored;
    }
    return const Result.success(null);
  }
}

/// A version accepted after its waiting copy was last stored is not waiting.
ProviderRulesState _settled(ProviderRulesState state) {
  final accepted = state.accepted;
  final received = state.received;
  if (accepted == null || received == null) return state;
  if (!accepted.sameRulesAs(received)) return state;
  return state.copyWith(clearReceived: true, declined: false);
}
