import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/result.dart';
import '../../data/network/network_servers_config.dart' as shared;
import '../../domain/server/server.dart';
import '../servers/servers_providers.dart';
import 'trusted_networks_providers.dart';

/// [shared.withNetworkServers] on the window's lists. The console binary
/// passes its own.
Result<Map<String, Object?>> withNetworkServers(
  Ref ref,
  Result<Map<String, Object?>> built, {
  required Result<Map<String, Object?>> Function(
    Server server, {
    String? containerName,
  })
  configOf,
}) {
  if (built case Failure()) return built;
  final rules = ref.watch(networkServersControllerProvider).value ?? const [];
  if (rules.isEmpty) return built;
  return shared.withNetworkServers(
    built,
    rules: rules,
    servers:
        ref.watch(serversControllerProvider).value?.servers.byId() ?? const {},
    configOf: configOf,
  );
}
