import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/install/dns_configurator.dart';
import '../../data/tunnel/tunnel_config_codec.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';
import 'connection_providers.dart';

part 'amnezia_dns_probe_providers.g.dart';

const AppLogger _logger = AppLogger('dns');

/// Null where the engine cannot ask, which says nothing about the resolver.
typedef ResolverProbe = Future<bool?> Function(String address);

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not wait out a probe.
@Riverpod(keepAlive: true)
ResolverProbe? resolverProbe(Ref ref) => null;

/// The digest of the session that found AmneziaDNS on its server: the notice
/// to reconnect says so for as long as that session runs.
@Riverpod(keepAlive: true)
class AmneziaDnsFound extends _$AmneziaDnsFound {
  @override
  String? build() => null;

  void foundIn(String sessionDigest) => state = sessionDigest;
}

enum AmneziaDnsAnswer {
  /// Where the session sought it: the server's record now says so.
  found,

  /// Where the server's record said it was, and the session asks it in vain.
  silent,
}

/// Asked once a session has settled, after [namesSettleDelay] and, before it is
/// called silent, again after [namesRetryDelays], of a server no scan reaches: at the address a seeking config keeps inside the tunnel
/// ([seeksAmneziaDns]), or of the resolver the session names by.
@Riverpod(keepAlive: true)
Future<AmneziaDnsAnswer?> amneziaDnsProbe(Ref ref) async {
  final probe = ref.watch(resolverProbeProvider);
  if (probe == null || !ref.watch(sessionSettledProvider)) return null;
  final config = ref.watch(runningTunnelConfigProvider);
  if (config == null) return null;
  final serverId = readString(config, ConfigKeys.sessionServerId);
  final digest = readString(config, ConfigKeys.sessionConfigDigest);
  if (serverId == null || digest == null) return null;
  final question = _questionOf(
    config,
    ref.read(serversControllerProvider).value?.servers.withId(serverId),
    ref.read(activeTrafficPolicyProvider),
  );
  if (question == null) return null;

  await Future<void>.delayed(namesSettleDelay);
  final bool? answered;
  try {
    answered = await askAgainOnSilence(
      ref,
      () => probe(question.address),
      // Silence is what seeking meets on every server that runs none.
      retries: question.seeking ? const [] : namesRetryDelays,
    );
  } on AppFailure catch (failure) {
    _logger.failure('The session could not ask for AmneziaDNS', failure);
    return null;
  }
  if (!ref.mounted || answered == null) return null;
  if (!question.seeking) {
    if (answered) return null;
    _logger.warning('AmneziaDNS did not answer through the session');
    return AmneziaDnsAnswer.silent;
  }
  if (!answered) return null;

  final server = ref
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId);
  if (server == null || hasAmneziaDns(server)) return null;
  _logger.info('AmneziaDNS answered through the session');
  ref.read(amneziaDnsFoundProvider.notifier).foundIn(digest);
  await ref
      .read(serversControllerProvider.notifier)
      .replace(withAmneziaDnsService(server));
  return AmneziaDnsAnswer.found;
}

/// With SSH the scan says what the server runs, and the session asks nothing.
({String address, bool seeking})? _questionOf(
  Map<String, Object?> config,
  Server? server,
  TrafficPolicy policy,
) {
  final sought = readStringList(config, ConfigKeys.probedResolvers);
  if (sought.isNotEmpty) return (address: sought.first, seeking: true);
  if (server == null ||
      server.credentials != null ||
      effectiveResolver(server, policy).source != ResolverSource.amneziaDns) {
    return null;
  }
  return (address: AmneziaDns.address, seeking: false);
}

enum NamesCheck { failing, amneziaDnsSilent }

/// One notice for both probes: a silent AmneziaDNS is why names fail, and is
/// worth saying even where the second resolver of the line still answers.
@Riverpod(keepAlive: true)
Future<NamesCheck?> namesCheck(Ref ref) async {
  final (resolve, amneziaDns) = await (
    ref.watch(namesResolveUnderTunnelProvider.future),
    ref.watch(amneziaDnsProbeProvider.future),
  ).wait;
  if (amneziaDns == AmneziaDnsAnswer.silent) return NamesCheck.amneziaDnsSilent;
  if (resolve == false) return NamesCheck.failing;
  return null;
}
