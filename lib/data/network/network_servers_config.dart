import '../../core/result.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/server/server.dart';
import '../config/config_keys.dart';
import 'trusted_networks_codec.dart';

/// [built] with the whole config of every server a network was given, for the
/// service to raise with the app closed. A container it cannot be raised by
/// gives way to the chosen one, a server with none of them is left out.
Result<Map<String, Object?>> withNetworkServers(
  Result<Map<String, Object?>> built, {
  required List<NetworkServerRule> rules,
  required Map<String, Server> servers,
  required Result<Map<String, Object?>> Function(
    Server server, {
    String? containerName,
  })
  configOf,
}) {
  if (built case Failure()) return built;
  if (rules.isEmpty) return built;
  final configs = <(String, String?), Result<Map<String, Object?>>>{};
  Map<String, Object?>? raisedBy(Server server, String? container) =>
      switch (configs.putIfAbsent((
        server.id,
        container,
      ), () => configOf(server, containerName: container))) {
        Success(:final value) => value,
        Failure() => null,
      };
  Map<String, Object?>? entryOf(NetworkServerRule rule) {
    final server = servers[rule.serverId];
    if (server == null) return null;
    final named = rule.containerOn(server)?.containerName;
    final byName = named == null ? null : raisedBy(server, named);
    final config = byName ?? raisedBy(server, null);
    if (config == null) return null;
    return {
      NetworkKeys.transport: rule.transport.name,
      if (rule.fingerprint case final fingerprint?)
        NetworkKeys.network: encodeFingerprint(fingerprint),
      if (byName != null) NetworkKeys.container: named,
      'config': config,
    };
  }

  final entries = [for (final rule in rules) ?entryOf(rule)];
  return switch (built) {
    Success(:final value) when entries.isNotEmpty => Result.success({
      ...value,
      ConfigKeys.networkServers: entries,
    }),
    _ => built,
  };
}
