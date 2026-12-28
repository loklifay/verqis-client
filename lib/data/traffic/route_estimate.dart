import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../geo/geo_sets.dart';
import 'local_network_set.dart';
import 'rule_translation.dart';

/// `inverted`: the tunnel takes the complement of the `named` ranges.
typedef RouteEstimate = ({int named, int countries, bool inverted});

extension RouteEstimateTotal on RouteEstimate {
  /// A floor when inverted: the complement is larger than the set subtracted
  /// (58 000 against 22 739 for Russia).
  int get total => named + countries;

  bool get isEmpty => total == 0;
}

/// A display cut-off, not a limit: nothing is refused at any number.
const int routeNoticeAbove = 1000;

/// Null where no routes are laid: XRay, the Android classifier. Counts through
/// [splitTunnelSites] so the figure is exactly what goes into the table.
RouteEstimate? estimateRoutes(
  TrafficPolicy policy, {
  required VpnProtocol? protocol,
  required bool onDesktop,
  required bool routesNames,
  required GeoSets geo,
  bool bypassLocalNetwork = false,
}) {
  if (protocol == null) return null;
  if (protocol == VpnProtocol.xray || protocol == VpnProtocol.ssXray) {
    return null;
  }
  if (classifierIsTheEngine(
    protocol: protocol,
    onDesktop: onDesktop,
    routesNames: routesNames,
  )) {
    return null;
  }

  final sites = splitTunnelSites(
    policy,
    protocol: protocol,
    routesNames: routesNames,
    localNetwork: bypassLocalNetwork ? LocalNetworkParts.of(policy) : null,
  );

  // The service lays country routes itself, never inverted with the list.
  var countries = 0;
  for (final rule in policy.rulesInForce) {
    // A provider's own table is not the device's, whose counts these are.
    if (rule.kind != RuleKind.geoip || rule.table != null) continue;
    // A refusal is a filter beside the routes, not a route.
    if (rule.direction == RuleDirection.block || rule.flow != null) continue;
    if (kindUnsupportedReason(
          rule,
          protocol: protocol,
          routesNames: routesNames,
        ) !=
        null) {
      continue;
    }
    countries += geo.prefixesOf(rule.value);
  }

  return (
    named: sites.addresses.length,
    countries: countries,
    inverted:
        sites.mode == SplitTunnelKeys.exclude && sites.addresses.isNotEmpty,
  );
}
