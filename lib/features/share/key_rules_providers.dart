import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../servers/servers_providers.dart';

part 'key_rules_providers.g.dart';

/// Kept in the container record so the condition is typed once per server.
/// Local state, stripped on export. The issued config carries its own copy.
@riverpod
class IssuedRulesController extends _$IssuedRulesController {
  @override
  KeyBoundRules build(String serverId, String containerName) =>
      _containerIn(ref.watch(serversControllerProvider).value?.servers)
          ?.issuedRules ??
      KeyBoundRules.empty;

  Future<Result<void>> save(KeyBoundRules rules) async {
    final servers = ref.read(serversControllerProvider).value?.servers;
    final server = servers?.withId(serverId);
    final container = server?.tunnelContainerNamed(containerName);
    if (server == null || container == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    return ref
        .read(serversControllerProvider.notifier)
        .replace(server.withContainer(container.copyWith(issuedRules: rules)));
  }

  ContainerConfig? _containerIn(List<Server>? servers) =>
      servers?.withId(serverId)?.tunnelContainerNamed(containerName);
}
