import 'dart:io';

import '../../core/ip/local_networks.dart';
import '../../core/ip/subnet.dart';
import '../config/tunnel_subnets.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';

/// The local network of one policy, cut once for a whole config: the built-in
/// prefixes and the ones named by hand, less those sent through the VPN, so no
/// reader can miss a hole.
final class LocalNetworkParts {
  factory LocalNetworkParts.of(TrafficPolicy policy) {
    final extra = acceptedExtraLocalNetworks(policy.extraLocalNetworks);
    final holes = acceptedLocalNetworksInTunnel(
      policy.localNetworksInTunnel,
      extra,
    );
    final routes = [
      for (final route in policy.localNetworkRoutes)
        for (final piece in subtractCidrs([route.network], holes))
          LocalNetworkRoute(network: piece, gateway: route.gateway),
    ];
    return LocalNetworkParts._(
      all: [
        ...subtractCidrs([...localNetworkPrefixes, ...extra], holes),
        for (final route in routes) route.network,
      ],
      routes: routes,
      connectedOnly: policy.localNetworksConnectedOnly,
    );
  }

  LocalNetworkParts._({
    required this.all,
    required this.routes,
    required this._connectedOnly,
  });

  /// As every engine and the kill switch receive it.
  final List<String> all;

  /// [TrafficPolicy.localNetworkRoutes] less what is sent through the VPN, each
  /// piece behind its network's gateway: the same pieces [all] holds, which the
  /// desktop service and Android match a gateway against exactly.
  final List<LocalNetworkRoute> routes;

  final bool _connectedOnly;

  /// The networks of [routes]: the desktop service bypasses one only while an
  /// adapter stands next to its gateway, so on the next network it may go
  /// through the VPN instead.
  late final List<String> behindGateways = [
    for (final route in routes) route.network,
  ];

  /// What of [all] leaves past the tunnel only where it overlaps a subnet of a
  /// network the device stands on. The platform narrows it, as only it knows
  /// those subnets. Empty unless the policy asks for it.
  late final List<String> connected = _connectedOnly
      ? _connectedAmong(all, behindGateways.toSet())
      : const [];

  /// What of [all] goes past the tunnel on any network.
  late final List<String> fixed = _without(all, {
    ...connected,
    ...behindGateways,
  });

  static List<String> _connectedAmong(List<String> all, Set<String> routed) => [
    for (final prefix in all)
      if (!routed.contains(prefix) &&
          connectedOnlyPrefixes.any((range) => _within(range, prefix)))
        prefix,
  ];

  static List<String> _without(List<String> all, Set<String> moving) => [
    for (final prefix in all)
      if (!moving.contains(prefix)) prefix,
  ];
}

/// [LocalNetworkParts.all] where the parts do not matter.
List<String> localNetworkSet(TrafficPolicy policy) =>
    LocalNetworkParts.of(policy).all;

/// What of each of [TrafficPolicy.localNetworkRoutes] got no route: the
/// platform names the pieces of [LocalNetworkParts.routes] whose gateway no
/// adapter stands near, and a route none of whose pieces it names is absent.
Map<LocalNetworkRoute, List<String>> unreachableLocalNetworkParts(
  TrafficPolicy policy,
  Iterable<LocalNetworkRoute> named,
) {
  final pieces = {
    for (final route in named)
      if ((normalizeCidr(route.network), _gatewayAddress(route.gateway)) case (
        final String network,
        final String gateway,
      ))
        (network, gateway),
  };
  final holes = _sentThroughVpn(policy);
  return {
    for (final route in policy.localNetworkRoutes)
      if ([
            for (final piece in subtractCidrs([route.network], holes))
              if (pieces.contains((piece, _gatewayAddress(route.gateway))))
                piece,
          ]
          case final parts when parts.isNotEmpty)
        route: parts,
  };
}

/// [TrafficPolicy.localNetworkRoutes] less the ones sent through the VPN whole.
List<LocalNetworkRoute> localNetworkRoutesPastVpn(TrafficPolicy policy) {
  final holes = _sentThroughVpn(policy);
  return [
    for (final route in policy.localNetworkRoutes)
      if (subtractCidrs([route.network], holes).isNotEmpty) route,
  ];
}

List<String> _sentThroughVpn(TrafficPolicy policy) =>
    acceptedLocalNetworksInTunnel(
      policy.localNetworksInTunnel,
      acceptedExtraLocalNetworks(policy.extraLocalNetworks),
    );

bool _within(String range, String prefix) {
  final [address, width] = prefix.split('/');
  return cidrContains(range, address) &&
      int.parse(range.split('/').last) <= int.parse(width);
}

/// What the form would have taken of [offered], one entry after another, so a
/// stored or imported list holds no network the form refuses.
List<String> acceptedExtraLocalNetworks(Iterable<String> offered) {
  final accepted = <String>[];
  for (final text in offered) {
    if (normalizeCidr(text) case final String cidr
        when extraLocalNetworkRefusal(cidr, accepted) == null) {
      accepted.add(cidr);
    }
  }
  return accepted;
}

/// What the form would have taken of [offered] beside [extra], one entry after
/// another.
List<String> acceptedLocalNetworksInTunnel(
  Iterable<String> offered,
  List<String> extra,
) {
  final accepted = <String>[];
  for (final text in offered) {
    if (normalizeCidr(text) case final String cidr
        when localNetworkInTunnelRefusal(cidr, extra, accepted) == null) {
      accepted.add(cidr);
    }
  }
  return accepted;
}

enum LocalNetworkRefusal {
  notASubnet,
  tooWide,
  alreadyLocal,
  notLocal,
  alreadyInTunnel,
  notAGateway,
  gatewayInside,
  alreadyRouted,
}

/// What the form would have taken of [offered], one entry after another.
List<LocalNetworkRoute> acceptedLocalNetworkRoutes(
  Iterable<LocalNetworkRoute> offered,
) {
  final accepted = <LocalNetworkRoute>[];
  for (final route in offered) {
    if (localNetworkRouteRefusal(route.network, route.gateway, accepted) !=
        null) {
      continue;
    }
    if ((normalizeCidr(route.network), _gatewayAddress(route.gateway)) case (
      final String network,
      final String gateway,
    )) {
      accepted.add(LocalNetworkRoute(network: network, gateway: gateway));
    }
  }
  return accepted;
}

/// A network may sit inside a private range, which is the usual case: the
/// range goes by the default gateway and this part of it by its own router.
LocalNetworkRefusal? localNetworkRouteRefusal(
  String network,
  String gateway,
  List<LocalNetworkRoute> routes,
) {
  final cidr = normalizeCidr(network);
  if (cidr == null) return LocalNetworkRefusal.notASubnet;
  final [address, width] = cidr.split('/');
  final family = InternetAddress(address).type;
  final narrowest = family == InternetAddressType.IPv6
      ? _narrowestIpv6
      : _narrowestIpv4;
  if (int.parse(width) < narrowest) return LocalNetworkRefusal.tooWide;
  final hop = _gateway(gateway);
  if (hop == null || hop.address.type != family) {
    return LocalNetworkRefusal.notAGateway;
  }
  if (cidrContains(cidr, hop.address.address)) {
    return LocalNetworkRefusal.gatewayInside;
  }
  return routes.any((route) => route.network == cidr)
      ? LocalNetworkRefusal.alreadyRouted
      : null;
}

String? _gatewayAddress(String text) => _gateway(text)?.spelled;

/// An IPv6 link-local gateway may name its adapter after `%`, by name or index.
({InternetAddress address, String spelled})? _gateway(String text) {
  final [address, ...zones] = text.trim().split('%');
  final typed = InternetAddress.tryParse(address);
  final parsed = typed == null
      ? null
      : InternetAddress.fromRawAddress(typed.rawAddress);
  if (parsed == null ||
      parsed.isLoopback ||
      parsed.isMulticast ||
      parsed.rawAddress.every((byte) => byte == 0)) {
    return null;
  }
  return switch (zones) {
    [] => (address: parsed, spelled: parsed.address),
    [final zone]
        when zone.trim().isNotEmpty &&
            parsed.type == InternetAddressType.IPv6 &&
            parsed.isLinkLocal =>
      (address: parsed, spelled: '${parsed.address}%${zone.trim()}'),
    _ => null,
  };
}

/// A link-local gateway with no adapter named: the platform lays its route
/// only where exactly one adapter has IPv6.
bool gatewayWithoutAdapter(String gateway) => switch (_gateway(gateway)) {
  (:final address, :final spelled) =>
    address.type == InternetAddressType.IPv6 &&
        address.isLinkLocal &&
        !spelled.contains('%'),
  null => false,
};

/// Only a part of a local network: anything else the bypass never took, and
/// the traffic rules are where it is sent elsewhere.
LocalNetworkRefusal? localNetworkInTunnelRefusal(
  String text,
  List<String> extra,
  List<String> inTunnel,
) {
  final cidr = normalizeCidr(text);
  if (cidr == null) return LocalNetworkRefusal.notASubnet;
  bool within(String held) =>
      cidrContains(held, cidr.split('/').first) &&
      int.parse(held.split('/').last) <= int.parse(cidr.split('/').last);
  if (!localNetworkPrefixes.any(within) && !extra.any(within)) {
    return LocalNetworkRefusal.notLocal;
  }
  return inTunnel.any(within) ? LocalNetworkRefusal.alreadyInTunnel : null;
}

/// Wider than this, a network named local would take a share of the internet
/// past the tunnel.
const int _narrowestIpv4 = 8;
const int _narrowestIpv6 = 16;

LocalNetworkRefusal? extraLocalNetworkRefusal(String text, List<String> extra) {
  final cidr = normalizeCidr(text);
  if (cidr == null) return LocalNetworkRefusal.notASubnet;
  final [address, width] = cidr.split('/');
  final parsed = InternetAddress(address);
  final narrowest = parsed.type == InternetAddressType.IPv6
      ? _narrowestIpv6
      : _narrowestIpv4;
  if (int.parse(width) < narrowest) return LocalNetworkRefusal.tooWide;
  final covered = [...localNetworkPrefixes, ...extra].any(
    (held) =>
        cidrContains(held, address) &&
        int.parse(held.split('/').last) <= int.parse(width),
  );
  return covered ? LocalNetworkRefusal.alreadyLocal : null;
}

typedef TypedLocalNetworks = ({
  List<String> taken,
  String rest,
  LocalNetworkRefusal? refusal,
});

/// A paste may carry several networks. Each is judged against [held] and the
/// ones taken before it. The refused ones stay as [TypedLocalNetworks.rest],
/// and the first refusal says why.
TypedLocalNetworks takeTypedLocalNetworks(
  String typed,
  List<String> held,
  LocalNetworkRefusal? Function(String text, List<String> held) refusalOf,
) {
  final taken = <String>[];
  final refused = <String>[];
  LocalNetworkRefusal? first;
  for (final piece in typed.split(_separators)) {
    if (piece.isEmpty) continue;
    final refusal = refusalOf(piece, [...held, ...taken]);
    if (refusal == null) {
      if (normalizeCidr(piece) case final String cidr) taken.add(cidr);
      continue;
    }
    refused.add(piece);
    first ??= refusal;
  }
  return (taken: taken, rest: refused.join(', '), refusal: first);
}

final RegExp _separators = RegExp(r'[\s,;]+');

typedef SubnetClash = ({
  String local,
  TunnelSubnet tunnel,
  List<String> inTunnel,
});

/// The tunnel's subnet over the network the device stands on, where the bypass
/// takes some of the overlap: [inTunnel] is that part, which goes through the
/// VPN all the same. What is sent through the VPN by hand is no clash.
SubnetClash? subnetClash(
  TrafficPolicy policy,
  String? local,
  List<TunnelSubnet> tunnel,
) {
  final network = local == null ? null : normalizeCidr(local);
  if (network == null) return null;
  final bypassed = localNetworkSet(policy);
  for (final subnet in tunnel) {
    final ours = subnet.network;
    final overlap = _within(network, ours)
        ? ours
        : _within(ours, network)
        ? network
        : null;
    if (overlap == null) continue;
    final clashing = subtractCidrs([
      overlap,
    ], subtractCidrs([overlap], bypassed))..sort(compareAddresses);
    if (clashing.isNotEmpty) {
      return (local: network, tunnel: subnet, inTunnel: clashing);
    }
  }
  return null;
}
