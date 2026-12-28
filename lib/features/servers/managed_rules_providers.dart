import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/subscription/provider_rules_codec.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/provider_rules.dart';
import '../home/connection_providers.dart';
import 'provider_rules_providers.dart';
import 'servers_providers.dart';

part 'managed_rules_providers.g.dart';

/// The body at the address, or null where nothing usable answered.
typedef ManagedRulesFetch = Future<String?> Function(Uri uri);

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not reach out.
@Riverpod(keepAlive: true)
ManagedRulesFetch? managedRulesFetch(Ref ref) => null;

/// A new version waiting on [serverId]. Each arrival is its own, so the notice
/// shows again for the next one.
final class ManagedRulesOffer {
  ManagedRulesOffer(this.serverId);

  final String serverId;
}

/// Asked once a session of a key that carries the mark has settled. A silent
/// server changes nothing held.
@Riverpod(keepAlive: true)
Future<ManagedRulesOffer?> managedRulesArrival(Ref ref) async {
  final fetch = ref.watch(managedRulesFetchProvider);
  if (fetch == null || !ref.watch(sessionSettledProvider)) return null;
  final config = ref.watch(runningTunnelConfigProvider);
  if (config == null) return null;
  final serverId = readString(config, ConfigKeys.sessionServerId);
  final containerName = readString(config, ConfigKeys.sessionContainer);
  final server = ref
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId);
  final source = server?.containers
      .where((container) => container.containerName == containerName)
      .firstOrNull
      ?.managedRules;
  if (server == null || source == null) return null;

  final body = await fetch(source.uri);
  if (!ref.mounted || body == null) return null;

  final read = await parseProviderRuleSetApart(body);
  if (!ref.mounted) return null;

  final key = ServerRuleSet(server.id).key;
  final rules = ref.read(providerRulesControllerProvider.notifier);
  final before = (await ref.read(providerRulesControllerProvider.future))[key];
  await rules.offer(key, read);
  final after = (await ref.read(providerRulesControllerProvider.future))[key];
  final waiting = after?.waiting;
  if (waiting == null) return null;
  final known = before?.waiting;
  return known != null && known.sameRulesAs(waiting)
      ? null
      : ManagedRulesOffer(server.id);
}
