import '../../core/result.dart';
import '../../domain/settings/settings_profile.dart';
import '../storage/secure_store.dart';
import 'settings_profiles_codec.dart';

/// Apart from the policy, so a profile's edit does not rewrite the standard
/// settings and an assignment does not rewrite the servers.
final class SettingsProfilesRepository {
  const SettingsProfilesRepository(this._store);

  final SecureStore _store;

  Future<Result<SettingsProfiles>> load() async =>
      switch (await _store.load()) {
        Success(:final value) => Result.success(readStoredProfiles(value)),
        Failure(:final failure) => Result.failure(failure),
      };

  /// [change] applied to the profiles as stored now: the window and the console
  /// binary edit the same document. Null writes nothing.
  Future<Result<SettingsProfiles>> update(
    SettingsProfiles? Function(SettingsProfiles profiles) change,
  ) async => switch (await _store.update(
    (stored) => switch (change(readStoredProfiles(stored))) {
      final changed? => storedProfilesDocument(changed),
      null => null,
    },
  )) {
    Success(:final value) => Result.success(readStoredProfiles(value)),
    Failure(:final failure) => Result.failure(failure),
  };
}
