import '../../core/result.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../storage/secure_store.dart';
import 'traffic_policy_codec.dart';

/// A document of its own, since [SecureStore] rewrites a document whole on
/// every save.
final class TrafficRepository {
  const TrafficRepository(this._store);

  final SecureStore _store;

  Future<Result<TrafficPolicy>> load() async {
    switch (await _store.load()) {
      case Success(:final value):
        return Result.success(readStoredPolicy(value));
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }

  Future<Result<void>> save(TrafficPolicy policy) => _store.save(
    <String, Object?>{PolicyKeys.policy: encodeTrafficPolicy(policy)},
  );

  /// [change] applied to the policy as stored now, not as a screen last read
  /// it: the window and the console binary edit the same document.
  Future<Result<TrafficPolicy>> update(
    TrafficPolicy Function(TrafficPolicy policy) change,
  ) async => switch (await _store.update(
    (stored) => <String, Object?>{
      PolicyKeys.policy: encodeTrafficPolicy(change(readStoredPolicy(stored))),
    },
  )) {
    Success(:final value) => Result.success(readStoredPolicy(value)),
    Failure(:final failure) => Result.failure(failure),
  };
}
