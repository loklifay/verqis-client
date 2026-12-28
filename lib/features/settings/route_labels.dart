import '../../data/traffic/route_explainer.dart';
import '../../domain/traffic/route_explanation.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../traffic/rule_labels.dart';

/// Answers differing only in the address are one card: a CDN name resolves to
/// a handful the engines answer alike.
List<({RouteFinding finding, List<String> addresses})> groupedRouteFindings(
  List<RouteFinding> findings,
) {
  final groups = <({RouteFinding finding, List<String> addresses})>[];
  for (final finding in findings) {
    final index = groups.indexWhere(
      (group) => _sameAnswer(group.finding, finding),
    );
    final address = finding.verdict.address;
    if (index < 0) {
      groups.add((finding: finding, addresses: [?address]));
    } else if (address != null) {
      groups[index].addresses.add(address);
    }
  }
  return groups;
}

bool _sameAnswer(RouteFinding first, RouteFinding second) {
  final a = first.verdict;
  final b = second.verdict;
  return a.direction == b.direction &&
      a.reason == b.reason &&
      a.ruleKind == b.ruleKind &&
      a.ruleValue == b.ruleValue &&
      a.prefix == b.prefix &&
      a.learned == b.learned &&
      a.moved == b.moved;
}

String routeDirectionLabel(RouteDirection direction, AppLocalizations l10n) =>
    switch (direction) {
      RouteDirection.tunnel => ruleDirectionLabel(RuleDirection.tunnel, l10n),
      RouteDirection.bypass => ruleDirectionLabel(RuleDirection.bypass, l10n),
      RouteDirection.bypassDpi => ruleDirectionLabel(
        RuleDirection.bypassDpi,
        l10n,
      ),
      RouteDirection.block => ruleDirectionLabel(RuleDirection.block, l10n),
      RouteDirection.local => l10n.routeCheckLocal,
    };

String routeReasonLine(RouteFinding finding, AppLocalizations l10n) {
  final verdict = finding.verdict;
  if (finding.localNetwork) return l10n.routeCheckLocalNetwork;
  final rule = finding.rule;
  final kind = rule?.kind ?? verdict.ruleKind;
  final value = rule?.displayValue ?? verdict.ruleValue;
  if (kind != null && value != null) {
    final group = finding.groupName;
    final kindLabel = ruleKindLabel(kind, l10n);
    // A list is known by its category, its value is a digest.
    if (kind == RuleKind.list && group != null) {
      return l10n.routeCheckRule(kindLabel, group);
    }
    return group == null
        ? l10n.routeCheckRule(kindLabel, value)
        : l10n.routeCheckRuleInGroup(kindLabel, value, group);
  }
  return switch (verdict.reason) {
    RouteReason.byDefault || RouteReason.rule => l10n.routeCheckByDefault,
    RouteReason.resolver => l10n.routeCheckResolverAddress,
    RouteReason.localNetwork => l10n.routeCheckLocalNetwork,
    RouteReason.foreignRule => l10n.routeCheckForeignRule,
    RouteReason.route => l10n.routeCheckRoute(verdict.prefix ?? ''),
    RouteReason.family => l10n.routeCheckFamily,
    RouteReason.tunnelSubnet => l10n.routeCheckTunnelSubnet(
      verdict.prefix ?? '',
    ),
  };
}
