import '../../domain/traffic/route_explanation.dart';
import '../../domain/traffic/rule_group.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../config/json_read.dart';
import '../config/xray_routing.dart';

/// The shape all three engines share:
/// `{"engine": ..., "explanations": [...], "resolver": {...}}`. Null for
/// anything unreadable, never half an answer.
RouteExplanation? parseRouteExplanation(String? encoded) {
  if (encoded == null || encoded.isEmpty) return null;
  final decoded = decodeJsonObject(encoded);
  if (decoded == null) return null;
  return routeExplanationOf(decoded);
}

/// For the desktop service, whose answer arrives already decoded.
RouteExplanation? routeExplanationOf(Map<String, Object?> decoded) {
  final engine = RouteEngine.values.asNameMap()[readString(decoded, 'engine')];
  if (engine == null) return null;
  final verdicts = <RouteVerdict>[];
  for (final entry in readObjectList(decoded, 'explanations')) {
    final verdict = engine == RouteEngine.xray
        ? _xrayVerdict(entry)
        : _verdict(entry);
    if (verdict == null) return null;
    verdicts.add(verdict);
  }
  if (verdicts.isEmpty) return null;

  final resolver = readObject(decoded, 'resolver');
  return RouteExplanation(
    engine: engine,
    verdicts: verdicts,
    resolver: ResolverRoute.values.asNameMap()[readString(resolver, 'route')],
    resolverAddress: readString(resolver, 'address'),
    chosenInTunnel: readBool(decoded, 'chosenInTunnel') ?? false,
    app: _appRoute(readObject(decoded, 'app')),
  );
}

/// Absent, or a verdict this client does not know, is no answer.
AppRoute? _appRoute(Map<String, Object?> entry) {
  final verdict = AppRouteVerdict.values
      .asNameMap()[readString(entry, 'verdict')];
  if (verdict == null) return null;
  final until = readInt(entry, 'pausedUntil');
  return AppRoute(
    verdict,
    reason: switch (readString(entry, 'reason')) {
      'always' => AppBlockReason.always,
      'network' => AppBlockReason.network,
      'new' => AppBlockReason.newApp,
      _ => null,
    },
    network: AppBlockNetwork.values.asNameMap()[readString(entry, 'network')],
    pausedUntil: until == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(until, isUtc: true),
    folder: readString(entry, 'folder'),
    owner: readString(entry, 'owner'),
    leftOut: readBool(entry, 'leftOut') ?? false,
    pending: readBool(entry, 'pending') ?? false,
  );
}

const Map<String, RouteReason> _reasons = {
  'rule': RouteReason.rule,
  'default': RouteReason.byDefault,
  'resolver': RouteReason.resolver,
  'localNetwork': RouteReason.localNetwork,
  'route': RouteReason.route,
  'family': RouteReason.family,
  'tunnelSubnet': RouteReason.tunnelSubnet,
};

RouteVerdict? _verdict(Map<String, Object?> entry) {
  final direction = RouteDirection.values
      .asNameMap()[readString(entry, 'direction')];
  final reason = _reasons[readString(entry, 'reason')];
  if (direction == null || reason == null) return null;
  final rule = readObject(entry, 'rule');
  final kind = RuleKind.values.asNameMap()[readString(rule, 'kind')];
  if (reason == RouteReason.rule && kind == null) return null;
  return RouteVerdict(
    address: readString(entry, 'address'),
    direction: direction,
    reason: reason,
    ruleKind: kind,
    ruleValue: readString(rule, 'value'),
    prefix: readString(entry, 'prefix'),
    learned: readBool(entry, 'learned') ?? false,
    moved: readBool(entry, 'moved') ?? false,
    sharedAddress: readBool(entry, 'sharedAddress') ?? false,
  );
}

/// The core answers with the outbound and the matched rule's `ruleTag`.
RouteVerdict? _xrayVerdict(Map<String, Object?> entry) {
  final address = readString(entry, 'address');
  final outbound = _outboundDirection(readString(entry, 'outbound'));
  if (readBool(entry, 'matched') != true) {
    return RouteVerdict(
      address: address,
      direction: outbound,
      reason: RouteReason.byDefault,
    );
  }
  final tag = XrayRuleTag.parse(readString(entry, 'ruleTag') ?? '');
  if (tag == null) {
    return RouteVerdict(
      address: address,
      direction: outbound,
      reason: RouteReason.foreignRule,
    );
  }
  final written = switch (tag.direction) {
    final RuleDirection direction => RouteDirection.values.byName(
      direction.name,
    ),
    null => outbound,
  };
  final kind = tag.kind;
  return RouteVerdict(
    address: address,
    direction: written,
    reason: switch (tag.origin) {
      XrayRuleTag.localNetwork => RouteReason.localNetwork,
      XrayRuleTag.resolver => RouteReason.resolver,
      XrayRuleTag.byDefault => RouteReason.byDefault,
      _ => kind == null ? RouteReason.foreignRule : RouteReason.rule,
    },
    ruleKind: kind,
    ruleValue: tag.value,
  );
}

/// Any outbound the policy did not add is a server of an imported document.
RouteDirection _outboundDirection(String? tag) => switch (tag) {
  XrayTags.direct => RouteDirection.bypass,
  XrayTags.directDpi => RouteDirection.bypassDpi,
  XrayTags.block => RouteDirection.block,
  _ => RouteDirection.tunnel,
};
