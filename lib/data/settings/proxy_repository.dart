import '../../core/result.dart';
import '../../domain/settings/proxy_profile.dart';
import '../storage/secure_store.dart';
import 'proxy_codec.dart';

final class ProxyRepository {
  const ProxyRepository(this._store);

  final SecureStore _store;

  Future<Result<ProxyProfile>> load() async {
    switch (await _store.load()) {
      case Success(:final value):
        final stored = value[ProxyKeys.profile];
        if (stored is! Map<String, Object?>) {
          return const Result.success(ProxyProfile.disabled);
        }
        return Result.success(decodeProxyProfile(stored));
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }

  Future<Result<void>> save(ProxyProfile profile) => _store.save(
    <String, Object?>{ProxyKeys.profile: encodeProxyProfile(profile)},
  );
}
