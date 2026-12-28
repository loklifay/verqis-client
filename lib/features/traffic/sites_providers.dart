import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/config/json_read.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/geo/geo_sets.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/protocol/vpn_protocol.dart';

import '../servers/servers_providers.dart';
import '../settings/settings_providers.dart';
import 'rule_list_providers.dart';
import 'traffic_providers.dart';

part 'sites_providers.g.dart';

const String sitesOrderKey = 'sites.order';

const Set<String> sitesPreferenceKeys = <String>{sitesOrderKey};

enum RulesOrder {
  /// The order they were added in.
  added,

  /// By what the rule matches on ([compareRuleValues]).
  value,

  /// In blocks of one kind ([compareRules]).
  kind,
}

/// Remembered, unlike the search and the filters.
@Riverpod(keepAlive: true)
class RulesOrderController extends _$RulesOrderController {
  @override
  RulesOrder build() =>
      enumNamed(
        RulesOrder.values,
        ref.watch(sharedPreferencesProvider).getString(sitesOrderKey),
      ) ??
      RulesOrder.added;

  Future<void> select(RulesOrder order) async {
    if (state == order) return;
    state = order;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(sitesOrderKey, order.name);
  }
}

/// Why a rule does not act now, one reason a rule.
enum RuleIdle {
  namesNotRoutable,
  setsNotMatched,
  namesOnSystemDns,
  flowNotRoutable,
  flowSwitchedOff,
  listsNotKept,

  /// A rule of the key about the same thing wins.
  overridden,
  tablesMissing,

  /// The tables at hand carry no such set.
  setUnknown,

  /// By hand, itself or with its category.
  switchedOff,
}

/// All that decides whether a rule acts besides the policy it stands in.
typedef RuleCircumstances = ({
  VpnProtocol? protocol,
  bool onDesktop,
  bool routesNames,
  bool flowConditions,
  bool systemDns,
  bool keepsRuleLists,
  bool matchesCategories,
  bool tablesMissing,
  GeoSets? sets,
});

@riverpod
RuleCircumstances ruleCircumstances(Ref ref) {
  final protocol = ref.watch(activeProtocolProvider);
  final onDesktop = ref.watch(onDesktopHostProvider);
  return (
    protocol: protocol,
    onDesktop: onDesktop,
    routesNames: ref.watch(nameRoutingProvider),
    flowConditions: ref.watch(ruleFlowConditionsControllerProvider),
    systemDns: systemDnsActs(
      ref.watch(editedTrafficPolicyProvider)?.systemDns ?? false,
      onDesktop: onDesktop,
      protocol: protocol,
    ),
    keepsRuleLists: ref.watch(serviceKeepsRuleListsProvider).value ?? true,
    matchesCategories: ref.watch(serviceMatchesCategoriesProvider),
    tablesMissing: ref.watch(geoTablesMissingProvider),
    sets: ref.watch(geoSetsProvider).value,
  );
}

extension RuleUnderCircumstances on RuleCircumstances {
  RuleUnsupportedReason? unsupported(TrafficRule rule) => ruleUnsupportedReason(
    rule,
    protocol: protocol,
    onDesktop: onDesktop,
    routesNames: routesNames,
    flowConditions: flowConditions,
    systemDns: systemDns,
    keepsRuleLists: keepsRuleLists,
    matchesCategories: matchesCategories,
  );

  bool needsTables(TrafficRule rule) =>
      tablesMissing &&
      (rule.kind == RuleKind.geoip || rule.kind == RuleKind.geosite);

  bool unnamed(TrafficRule rule) =>
      !needsTables(rule) && sets?.names(rule.kind, rule.value) == false;

  RuleIdle? idle(
    TrafficRule rule, {
    bool categoryOff = false,
    bool overridden = false,
  }) => categoryOff || !rule.enabled
      ? RuleIdle.switchedOff
      : switch (unsupported(rule)) {
          RuleUnsupportedReason.namesNotRoutable => RuleIdle.namesNotRoutable,
          RuleUnsupportedReason.setsNotMatched => RuleIdle.setsNotMatched,
          RuleUnsupportedReason.namesOnSystemDns => RuleIdle.namesOnSystemDns,
          RuleUnsupportedReason.flowNotRoutable => RuleIdle.flowNotRoutable,
          RuleUnsupportedReason.flowSwitchedOff => RuleIdle.flowSwitchedOff,
          RuleUnsupportedReason.listsNotKept => RuleIdle.listsNotKept,
          null when overridden => RuleIdle.overridden,
          null when needsTables(rule) => RuleIdle.tablesMissing,
          null when unnamed(rule) => RuleIdle.setUnknown,
          null => null,
        };
}

/// Matches both forms of the value (`рф` and `xn--p1ai`). A query naming
/// [groupName] keeps the whole category. Empty [directions] or [kinds] means all.
List<TrafficRule> viewRules(
  List<TrafficRule> rules, {
  required String query,
  String? groupName,
  Set<RuleDirection> directions = const {},
  Set<RuleKind> kinds = const {},
  RulesOrder order = RulesOrder.added,
  bool bypass = true,
}) {
  final needle = query.trim().toLowerCase();
  final named =
      needle.isEmpty || (groupName?.toLowerCase().contains(needle) ?? false);
  final kept = <TrafficRule>[
    for (final rule in rules)
      // A list's value is its digest, which no query is about.
      if (named ||
          (rule.kind != RuleKind.list &&
              (rule.displayValue.toLowerCase().contains(needle) ||
                  rule.value.toLowerCase().contains(needle))))
        if (directions.isEmpty ||
            directions.contains(
              rule.direction.withoutTheBypass(enabled: bypass),
            ))
          if (kinds.isEmpty || kinds.contains(rule.kind)) rule,
  ];

  return switch (order) {
    RulesOrder.added => kept,
    RulesOrder.value => kept..sort(compareRuleValues),
    RulesOrder.kind => kept..sort(compareRules),
  };
}

/// The lists of the rules screen under one set of filters.
typedef ArrangedRules = ({
  List<({RuleGroup group, List<TrafficRule> rules})> groups,
  List<TrafficRule> ungrouped,
  List<TrafficRule> fromKey,

  /// How many rules of the lists before [RuleIdle] filters them each reason
  /// stops, without the reasons that stop none.
  Map<RuleIdle, int> idle,
});

/// [viewRules] over every list of the rules screen, kept until it is asked for
/// something else: picking rules out rebuilds the screen at each step.
final class RulesArranger {
  Object? _asked;
  ArrangedRules? _arranged;

  /// The sets are compared by identity, so a change comes as another set.
  ArrangedRules arrange(
    TrafficPolicy policy, {
    required List<TrafficRule> keyRules,
    required String query,
    required Set<RuleDirection> directions,
    required Set<RuleKind> kinds,
    required Set<RuleIdle> idle,
    required RuleCircumstances circumstances,
    required RulesOrder order,
    required bool bypass,
  }) {
    final asked = (
      policy,
      keyRules,
      query,
      directions,
      kinds,
      idle,
      circumstances,
      order,
      bypass,
    );
    if (_arranged case final kept? when asked == _asked) return kept;

    final counts = <RuleIdle, int>{};
    final overriding = keyRules.toSet();
    List<TrafficRule> shown(
      List<TrafficRule> rules, {
      RuleGroup? group,
      bool ofKey = false,
      RulesOrder order = RulesOrder.added,
    }) {
      final viewed = viewRules(
        rules,
        query: query,
        groupName: group?.name,
        directions: directions,
        kinds: kinds,
        order: order,
        bypass: bypass,
      );
      final kept = <TrafficRule>[];
      for (final rule in viewed) {
        final reason = circumstances.idle(
          rule,
          categoryOff: group?.enabled == false,
          overridden: !ofKey && overriding.contains(rule),
        );
        if (reason != null) counts[reason] = (counts[reason] ?? 0) + 1;
        if (idle.isEmpty || idle.contains(reason)) kept.add(rule);
      }
      return kept;
    }

    final split = policy.rulesByGroup;
    final arranged = (
      groups: [
        // A category keeps the order a drag sets.
        for (final group in policy.groups)
          (
            group: group,
            rules: shown(
              split.byGroup[group.id] ?? const <TrafficRule>[],
              group: group,
            ),
          ),
      ],
      ungrouped: shown(split.ungrouped, order: order),
      fromKey: shown(keyRules, ofKey: true),
      idle: counts,
    );
    _asked = asked;
    _arranged = arranged;
    return arranged;
  }
}
