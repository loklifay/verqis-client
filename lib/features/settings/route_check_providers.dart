import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/config/config_keys.dart';
import '../../data/traffic/route_explainer.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../data/tunnel/tunnel_config_codec.dart';
import '../../domain/traffic/resolver_comparison.dart';
import '../home/connection_providers.dart';
import '../servers/servers_providers.dart';

part 'route_check_providers.g.dart';

/// Kept alive: the network check reads it from a controller that is.
@Riverpod(keepAlive: true)
RouteExplainer routeExplainer(Ref ref) =>
    RouteExplainer(ref.watch(tunnelChannelProvider));

typedef ResolverComparer = Future<ResolverComparison?> Function(String name);

/// Asks the session's first resolver through the tunnel against the network's.
/// Null where no session names its resolver or the engine cannot ask.
@Riverpod(keepAlive: true)
ResolverComparer resolverComparer(Ref ref) {
  final channel = ref.watch(tunnelChannelProvider);
  return (name) async {
    final resolver = _sessionResolver(ref);
    if (resolver == null) return null;
    return channel.compareResolvers(name, resolver);
  };
}

/// As the running config carries it or, where the tunnel was raised past this
/// window, as this window would have built it.
String? _sessionResolver(Ref ref) {
  if (ref.read(runningTunnelConfigProvider)?[ConfigKeys.dns1]
      case final String running when running.isNotEmpty) {
    return running;
  }
  final server = ref.read(activeServerProvider);
  if (server == null) return null;
  return primaryResolverOf(server, ref.read(effectiveTrafficPolicyProvider));
}
