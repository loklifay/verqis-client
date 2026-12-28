import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/diagnostics/network_check.dart';
import '../../data/desktop/leak_probe.dart';
import '../../data/diagnostics/network_check_runner.dart';
import '../../data/install/dns_configurator.dart';
import '../../data/traffic/route_explainer.dart';
import '../../data/tunnel/tunnel_channel.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../home/connection_fallback_providers.dart';
import '../home/connection_providers.dart';
import '../home/system_proxy_providers.dart';
import '../home/tunnel_exit_providers.dart';
import '../home/tunnel_silence_providers.dart';
import '../networks/trusted_networks_providers.dart';
import '../servers/servers_providers.dart';
import 'route_check_providers.dart';

part 'network_check_providers.g.dart';

/// Null where the live session is not XRay's or names no resolver.
UdpAsker? _udpAsker(Map<String, Object?>? running, TunnelChannel channel) {
  if (running == null) return null;
  final protocol = VpnProtocol.fromWireName(
    readString(running, ConfigKeys.protocol) ?? '',
  );
  if (!(protocol?.runsOnXray ?? false)) return null;
  final resolvers = {
    for (final key in [ConfigKeys.dns1, ConfigKeys.dns2])
      if (readString(running, key) case final address? when address.isNotEmpty)
        address,
  };
  if (resolvers.isEmpty) return null;
  return UdpAsker(resolvers: [...resolvers], ask: channel.probeResolver);
}

/// Kept in memory until the application closes, so a later snapshot carries
/// it.
@Riverpod(keepAlive: true)
class NetworkCheckController extends _$NetworkCheckController {
  @override
  NetworkCheck? build() => null;

  bool get _running => state?.complete == false;

  /// [target] null leaves the step about one name out.
  Future<void> run(RouteTarget? target) async {
    if (_running) return;
    final connected =
        ref.read(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    // The session's own port, not the profile: an edit waits for a reconnect.
    final proxyPort = connected
        ? ref.read(proxySessionControllerProvider).port
        : null;
    final policy = ref.read(effectiveTrafficPolicyProvider);
    final ipv6 = ref.read(ipv6InEffectProvider);
    await runNetworkCheck(
      NetworkCheckSources(
        connected: connected,
        policy: policy,
        proxyMode: proxyPort != null,
        server: ref.read(activeServerProvider),
        ipv6Past: ipv6.unread ? null : ipv6.mode == Ipv6Mode.bypass,
        routerKeepsStun: ref.read(classifyingSessionProvider),
        sample: () => ref.read(tunnelStatisticsControllerProvider),
        chained: ref.read(sessionChainProvider) != null,
        window: ref.read(handshakeThresholdControllerProvider).value,
        silent: () =>
            ref.read(tunnelSilenceProvider) ||
            ref.read(unansweredSessionProvider),
        exitProbe: ref.read(exitProbeProvider),
        nameProbe: ref.read(nameProbeProvider),
        systemProxy: ref.read(systemProxySupportedProvider)
            ? ref.read(systemProxyCheckProvider)
            : null,
        proxyPort: proxyPort,
        explain: (target) =>
            ref.read(routeExplainerProvider).explain(target, policy),
        amneziaDns:
            ref.read(runningTunnelConfigProvider)?[ConfigKeys.dns1] ==
                AmneziaDns.address
            ? AmneziaDnsAsker.through(ref.read(tunnelChannelProvider))
            : null,
        udp: _udpAsker(
          ref.read(runningTunnelConfigProvider),
          ref.read(tunnelChannelProvider),
        ),
        killSwitch: _killSwitchAsker(),
      ),
      now: DateTime.now(),
      target: target,
      report: (check) => state = check,
    );
  }

  KillSwitchAsker? _killSwitchAsker() {
    final probe = platformLeakProbe();
    if (probe == null) return null;
    return KillSwitchAsker(
      server: ref.read(sessionEntryControllerProvider),
      subnet: ref.read(serviceNetworkControllerProvider)?.fingerprint.subnet,
      probe: probe,
    );
  }
}
