import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/ip/local_networks.dart';
import '../../core/ip/subnet.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/traffic/route_explanation.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../config/xray_routing.dart' show fakeDnsPool;
import '../tunnel/tunnel_channel.dart';
import 'local_network_set.dart';

const AppLogger _logger = AppLogger('route');

typedef AddressLookup = Future<List<String>> Function(String name);

const Duration _lookupTimeout = Duration(seconds: 5);

/// A name with more is a CDN, and the first few show a split as well as the
/// fortieth.
const int _addressLimit = 8;

typedef RouteTarget = ({String name, String? address});

/// An address as it stands, a name or a link as its host in punycode, null for
/// anything else.
RouteTarget? routeTargetOf(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return null;
  final address = InternetAddress.tryParse(trimmed);
  if (address != null) return (name: '', address: address.address);
  final name = normalizeRuleValue(RuleKind.domain, trimmed);
  if (name == null || name.isEmpty) return null;
  return (name: name, address: null);
}

Future<List<String>> _systemLookup(String name) async {
  try {
    final found = await InternetAddress.lookup(name).timeout(_lookupTimeout);
    return [for (final address in found) address.address];
  } on TimeoutException {
    _logger.warning('A name asked about did not resolve in time');
    return const [];
  } on SocketException catch (error, stackTrace) {
    _logger.warning('A name asked about did not resolve', error, stackTrace);
    return const [];
  }
}

@immutable
final class RouteFinding {
  const RouteFinding(
    this.verdict, {
    this.rule,
    this.groupName,
    this.localNetworks = localNetworkPrefixes,
  });

  final RouteVerdict verdict;
  final TrafficRule? rule;
  final String? groupName;

  /// The set the bypass named when the verdict was given.
  final List<String> localNetworks;

  /// The classifier names the bypass's own rule as it would any address rule.
  bool get localNetwork =>
      verdict.reason == RouteReason.localNetwork ||
      rule == null &&
          switch (verdict.reason) {
            RouteReason.route => localNetworks.contains(verdict.prefix),
            RouteReason.rule =>
              verdict.ruleKind == RuleKind.ip &&
                  localNetworks.contains(verdict.ruleValue),
            _ => false,
          };
}

@immutable
final class RouteReport {
  const RouteReport({
    required this.target,
    required this.addresses,
    required this.explanation,
    required this.findings,
    this.uncounted = const [],
    this.app,
  });

  final RouteTarget target;

  /// The app the question named, a package or an executable path.
  final String? app;

  final List<String> addresses;

  /// Null where no engine could answer.
  final RouteExplanation? explanation;
  final List<RouteFinding> findings;

  /// The rules for some flows alone that match the target. The answer is about
  /// all of its flows.
  final List<TrafficRule> uncounted;

  bool get unresolved => target.address == null && addresses.isEmpty;

  /// An app was named and the session, an older service, did not say what
  /// it does with it.
  bool get appUnanswered => app != null && explanation?.app == null;

  /// Resolved to an XRay FakeDNS stand-in: the core routes it by the name.
  bool get pooled =>
      addresses.any((address) => cidrContains(fakeDnsPool, address));
}

/// Resolves the name through the system, as the browser would, then asks the
/// live engine about the name and its addresses together, as a flow carries
/// both.
final class RouteExplainer {
  RouteExplainer(this._channel, {AddressLookup? lookup})
    : _lookup = lookup ?? _systemLookup;

  final TunnelChannel _channel;
  final AddressLookup _lookup;

  /// An [app] asks what the session does with that app's flows as well.
  Future<RouteReport> explain(
    RouteTarget target,
    TrafficPolicy policy, {
    String? app,
  }) async {
    final (:addresses, :explanation) = await _ask(target, app: app);
    return RouteReport(
      target: target,
      app: app,
      addresses: addresses,
      explanation: explanation,
      findings: explanation == null
          ? const []
          : attributeRoute(explanation, policy, name: target.name),
      uncounted: explanation == null
          ? const []
          : _uncounted(explanation.engine, policy, target.name, addresses),
    );
  }

  /// A country and a category of names are left out, as only the engine reads
  /// them.
  List<TrafficRule> _uncounted(
    RouteEngine engine,
    TrafficPolicy policy,
    String name,
    List<String> addresses,
  ) => [
    for (final rule in policy.rulesInForce)
      if (rule.flow case final flow?
          when engine != RouteEngine.xray || !_askedByXray(flow))
        if (rule.kind == RuleKind.ip
            ? addresses.any((address) => cidrContains(rule.value, address))
            : name.isNotEmpty && ruleMatchesName(rule, name))
          rule,
  ];

  /// The XRay core is asked about TCP 443, so a rule for it is counted.
  bool _askedByXray(FlowCondition flow) =>
      flow.network != RuleNetwork.udp &&
      (flow.ports.isEmpty || flow.ports.any((range) => range.contains(443)));

  /// The engine's answer alone, for a caller with no rule to name.
  Future<RouteExplanation?> ask(RouteTarget target) async =>
      (await _ask(target)).explanation;

  Future<({List<String> addresses, RouteExplanation? explanation})> _ask(
    RouteTarget target, {
    String? app,
  }) async {
    final address = target.address;
    final addresses = address != null
        ? [address]
        : (await _lookup(target.name)).toSet().take(_addressLimit).toList();
    return (
      addresses: addresses,
      explanation: await _channel.explainRoute(
        target.name,
        addresses,
        app: app,
      ),
    );
  }
}

/// Names what the engine already chose, deciding nothing: the XRay core
/// answers with a routing rule holding many policy rules, the service with a
/// route.
List<RouteFinding> attributeRoute(
  RouteExplanation explanation,
  TrafficPolicy policy, {
  required String name,
}) => [
  for (final verdict in explanation.verdicts)
    _finding(verdict, policy.rulesInForce, policy, name),
];

RouteFinding _finding(
  RouteVerdict verdict,
  List<TrafficRule> rules,
  TrafficPolicy policy,
  String name,
) {
  final rule = switch (verdict.reason) {
    RouteReason.rule => _ruleOf(verdict, rules, name),
    RouteReason.route => _routeOf(verdict, rules),
    _ => null,
  };
  if (rule == null) {
    return RouteFinding(verdict, localNetworks: localNetworkSet(policy));
  }
  return RouteFinding(
    verdict.ruleValue == null ? verdict.withRuleValue(rule.value) : verdict,
    rule: rule,
    groupName: policy.groupOf(rule.groupId)?.name,
  );
}

TrafficRule? _ruleOf(
  RouteVerdict verdict,
  List<TrafficRule> rules,
  String name,
) {
  final kind = verdict.ruleKind;
  if (kind == null) return null;
  final value = verdict.ruleValue;
  final candidates = [
    for (final rule in rules)
      if (rule.kind == kind && _sameWay(rule.direction, verdict.direction))
        rule,
  ];
  if (value != null) {
    final lowered = value.toLowerCase();
    for (final rule in candidates) {
      if (rule.value.toLowerCase() == lowered) return rule;
    }
    return null;
  }
  final address = verdict.address;
  return switch (kind) {
    RuleKind.domain || RuleKind.zone => _deepest([
      for (final rule in candidates)
        if (ruleMatchesName(rule, name)) rule,
    ]),
    RuleKind.regex =>
      candidates.where((rule) => ruleMatchesName(rule, name)).firstOrNull,
    RuleKind.ip when address != null => _narrowest([
      for (final rule in candidates)
        if (cidrContains(rule.value, address)) rule,
    ]),
    _ => null,
  };
}

TrafficRule? _routeOf(RouteVerdict verdict, List<TrafficRule> rules) {
  final prefix = verdict.prefix;
  if (prefix == null) return null;
  for (final rule in rules) {
    if (!_sameWay(rule.direction, verdict.direction)) continue;
    if (rule.kind == RuleKind.ip && normalizeCidr(rule.value) == prefix) {
      return rule;
    }
  }
  return null;
}

/// An engine without the DPI bypass reports it as a plain bypass.
bool _sameWay(RuleDirection rule, RouteDirection engine) =>
    rule.name == engine.name || rule.leavesTunnel && engine.leavesTunnel;

TrafficRule? _deepest(List<TrafficRule> rules) => rules.isEmpty
    ? null
    : rules.reduce(
        (best, rule) =>
            rule.kind == RuleKind.domain ||
                best.kind != RuleKind.domain &&
                    rule.value.length > best.value.length
            ? rule
            : best,
      );

TrafficRule? _narrowest(List<TrafficRule> rules) => rules.isEmpty
    ? null
    : rules.reduce(
        (best, rule) => _bitsOf(rule.value) > _bitsOf(best.value) ? rule : best,
      );

int _bitsOf(String cidr) {
  final slash = cidr.indexOf('/');
  return slash < 0 ? 128 : int.tryParse(cidr.substring(slash + 1)) ?? 0;
}
