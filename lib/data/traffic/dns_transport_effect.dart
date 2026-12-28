import '../../core/ip/local_networks.dart';
import '../../core/ip/subnet.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';

/// What the chosen transport actually does to this connection, since which
/// network it hides the names from depends on where the query goes.
enum DnsTransportEffect {
  off,

  /// No certificate authority issues one for a private address, such as
  /// AmneziaDNS inside a server.
  privateResolver,

  /// The phone's WireGuard-family resolver has no QUIC stack, so the names go
  /// out plain.
  phoneNoQuic,

  /// The XRay core has no DNS-over-TLS, so the names go out plain.
  xrayNoTls,

  /// The proxy port resolves with plain DNS whatever is chosen, so the TLS or
  /// HTTPS wrapper is never added to this session's queries.
  proxyPlain,

  /// The network's own resolvers are asked, in plain DNS.
  systemDns,

  /// The XRay core dials DNS-over-QUIC through the system, past the tunnel
  /// whatever the rules say.
  xrayPastTheTunnel,

  /// For that reason DNS-over-QUIC is left out where no query may leave past
  /// the tunnel, so the names go through it in plain.
  xrayNoQuicInTunnel,

  /// Already encrypted by the tunnel, only who at the far end reads the name
  /// changes.
  throughTheTunnel,

  /// The network stops seeing the names and the resolver's owner starts.
  pastTheTunnel,
}

/// False for a private or loopback address, which no certificate covers.
/// Decided by the address, not the field: the original writes the exporting
/// device's public resolvers into every key, so `dns1` is usually public.
bool resolverCanBeEncrypted(String resolver) {
  final address = resolver.trim();
  if (address.isEmpty) return false;
  if (cidrContains('127.0.0.0/8', address) || address == '::1') return false;
  return !localNetworkPrefixes.any((prefix) => cidrContains(prefix, address));
}

/// Pure, so the DNS screen can answer before a tunnel exists and the session
/// card while one is up.
DnsTransportEffect dnsTransportEffect(
  TrafficPolicy policy, {
  required String primaryResolver,
  required VpnProtocol? protocol,
  required bool onDesktop,
  required bool viaProxy,
}) {
  if (!policy.dnsTransport.isEncrypted) return DnsTransportEffect.off;
  // The proxy port forwards names with plain DNS on both platforms.
  if (viaProxy) return DnsTransportEffect.proxyPlain;
  if (systemDnsActs(
    policy.systemDns,
    onDesktop: onDesktop,
    protocol: protocol,
  )) {
    return DnsTransportEffect.systemDns;
  }
  if (!resolverCanBeEncrypted(primaryResolver)) {
    return DnsTransportEffect.privateResolver;
  }

  if (protocol == VpnProtocol.xray || protocol == VpnProtocol.ssXray) {
    return switch (policy.dnsTransport) {
      DnsTransport.tls => DnsTransportEffect.xrayNoTls,
      DnsTransport.quic =>
        policy.tunnelOnlyDns
            ? DnsTransportEffect.xrayNoQuicInTunnel
            : DnsTransportEffect.xrayPastTheTunnel,
      DnsTransport.https || DnsTransport.plain => _byDefaultDirection(policy),
    };
  }

  if (!onDesktop && policy.dnsTransport == DnsTransport.quic) {
    return DnsTransportEffect.phoneNoQuic;
  }
  return _byDefaultDirection(policy);
}

/// The resolvers are reached by the routing table, so this is the session's
/// default direction. A rule on the resolver's own address is not considered.
DnsTransportEffect _byDefaultDirection(TrafficPolicy policy) {
  if (policy.tunnelOnlyDns) return DnsTransportEffect.throughTheTunnel;
  final unlistedLeaves = policy.defaultInForce.leavesTunnel;
  final onlyChosenApplications =
      policy.appsEnabled &&
      policy.appsMode == AppsMode.onlyListed &&
      policy.activeAppPaths.isNotEmpty;

  return unlistedLeaves || onlyChosenApplications
      ? DnsTransportEffect.pastTheTunnel
      : DnsTransportEffect.throughTheTunnel;
}
