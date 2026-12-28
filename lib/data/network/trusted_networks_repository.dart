import '../../core/result.dart';
import '../../domain/network/trusted_network.dart';
import '../storage/secure_store.dart';
import 'trusted_networks_codec.dart';

typedef NetworkRules = ({
  List<TrustedNetwork> trusted,
  List<NetworkServerRule> servers,
});

/// Encrypted: trusted subnets and routers name where a person spends days.
/// Both lists live in one document.
final class TrustedNetworksRepository {
  const TrustedNetworksRepository(this._store);

  final SecureStore _store;

  Future<Result<NetworkRules>> loadAll() async => switch (await _store.load()) {
    Success(:final value) => Result.success(decode(value)),

    Failure(:final failure) => Result.failure(failure),
  };

  /// On the document as stored now, answering what it holds since.
  Future<Result<NetworkRules>> change(
    NetworkRules Function(NetworkRules rules) change,
  ) async =>
      switch (await _store.update((stored) => encode(change(decode(stored))))) {
        Success(:final value) => Result.success(decode(value)),
        Failure(:final failure) => Result.failure(failure),
      };

  /// Whoever writes the document writes both lists through this.
  static Map<String, Object?> encode(NetworkRules rules) => <String, Object?>{
    NetworkKeys.trustedNetworks: <String, Object?>{
      ...encodeTrustedNetworks(rules.trusted),
      if (rules.servers.isNotEmpty)
        NetworkKeys.servers: encodeNetworkServers(rules.servers),
    },
  };

  static NetworkRules decode(Map<String, Object?> document) {
    final stored = document[NetworkKeys.trustedNetworks];
    if (stored is! Map<String, Object?>) return (trusted: [], servers: []);
    return (
      trusted: decodeTrustedNetworks(stored),
      servers: decodeNetworkServers(stored),
    );
  }
}
