import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../core/ip/subnet.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/held_update.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'rule_draft_preview.dart';
import 'rule_list_index.dart';

/// Where a control name goes under one policy.
@immutable
final class ControlVerdict {
  const ControlVerdict({this.way, this.rule, this.entry});

  /// Null where the rules here do not settle it: a country, a category, a rule
  /// for some flows only, a resolver rule or a list that did not read.
  final RuleDirection? way;

  /// Null where the default decides.
  final TrafficRule? rule;

  /// The entry of [rule] where it is a list.
  final RuleListEntry? entry;
}

/// A control name of one policy, null [profileId] for the standard one, under
/// the rules in force and under the rules an update would leave.
@immutable
final class ControlCheck {
  const ControlCheck({
    required this.profileId,
    required this.name,
    required this.expected,
    required this.before,
    required this.after,
    this.stray,
  });

  final String? profileId;

  /// As the favorites spell it.
  final String name;
  final RuleDirection expected;
  final ControlVerdict before;

  /// Of [stray] where there is one.
  final ControlVerdict after;

  /// What the update sends another way inside a control zone that itself still
  /// goes as expected, spelled as a favorite.
  final String? stray;

  /// Only a name that went as expected and surely would not any more: one that
  /// already strays is not the update's doing.
  bool get turned =>
      before.way == expected && after.way != null && after.way != expected;

  /// Went as expected, and the rules after do not say where it goes.
  bool get lost => before.way == expected && after.way == null;
}

/// The rules of one policy before and after an update, with what is expected of
/// them.
@immutable
final class ControlledRules {
  const ControlledRules({
    required this.profileId,
    required this.routes,
    required this.before,
    required this.after,
  });

  ControlledRules.of(
    this.profileId, {
    required TrafficPolicy before,
    required TrafficPolicy after,
  }) : routes = before.controlRoutes,
       before = _askedOf(before, before.controlRoutes.keys),
       after = _askedOf(after, before.controlRoutes.keys);

  /// The rules go to another isolate by copy, and a list may bring twenty
  /// thousand networks that say nothing about a name.
  static ActingRules _askedOf(TrafficPolicy policy, Iterable<String> names) {
    final acting = ActingRules.of(policy, resolverRulesAct: true);
    if (names.any(favoriteIsAddress)) return acting;
    return ActingRules(
      rules: [
        for (final rule in acting.rules)
          if (rule.kind != RuleKind.ip) rule,
      ],
      directions: acting.directions,
      otherwise: acting.otherwise,
    );
  }

  final String? profileId;
  final Map<String, RuleDirection> routes;
  final ActingRules before;
  final ActingRules after;
}

/// A policy a fetched list is written to, null [profileId] for the standard one.
typedef ControlledPolicy = ({String? profileId, TrafficPolicy policy});

/// The standard policy under a null id, and each of [profiles] with rules of
/// its own over it: the copies a fetched list is written to.
List<ControlledPolicy> controlledPolicies(
  TrafficPolicy standard,
  SettingsProfiles? profiles,
) => [
  (profileId: null, policy: standard),
  for (final profile in profiles?.profiles ?? const <SettingsProfile>[])
    if (profile.rules != null)
      (
        profileId: profile.id,
        policy: TrafficPolicy.of(
          device: standard.device,
          session: profile.over(standard.session),
        ),
      ),
];

/// [policies] as [set] would leave their category [groupId], those without it
/// left out.
List<ControlledRules> controlledByUpdate(
  List<ControlledPolicy> policies,
  String groupId,
  RuleListSet set,
) => [
  for (final (:profileId, :policy) in policies)
    if (set.takenBy(policy, groupId) case final updated
        when !identical(updated, policy))
      ControlledRules.of(profileId, before: policy, after: updated),
];

/// The rule of one's own that keeps [check] going as expected: a hand-written
/// rule wins over a list's entry of the same value.
TrafficRule? ruleKeeping(ControlCheck check) {
  final name = check.stray ?? check.name;
  final zone = zoneOfFavorite(name);
  return parseRule(
    kind: zone != null
        ? RuleKind.zone
        : favoriteIsAddress(name)
        ? RuleKind.ip
        : RuleKind.domain,
    value: zone ?? name,
    direction: check.expected,
  );
}

/// How many entries a held set holds against the one in force.
typedef ListSetChange = ({int before, int after, int added, int removed});

typedef _ListBytes = Map<String, Uint8List>;

typedef ControlJudgement = ({List<ControlCheck> checks, String? setDigest});

/// Off the UI isolate and with no question to the network. [set] is the update
/// being judged, null while only the rules in force are asked about.
Future<ControlJudgement> checkControlRoutes(
  List<ControlledRules> policies,
  RuleListReader read, {
  RuleListSet? set,
}) async => _judgedOver(policies, set, await _filesOf(policies, read));

Future<ControlJudgement> _judgedOver(
  List<ControlledRules> policies,
  RuleListSet? set,
  _ListBytes files,
) => overRuleLists(
  files,
  (lists) =>
      (checks: _judgeControlRoutes(policies, lists), setDigest: set?.digest),
);

/// Where the control names go and, under an update, how it changes its
/// category.
typedef ControlReview = ({List<ControlCheck> checks, ListSetChange change});

/// [reviewControlRoutes] off the UI isolate, the lists read by [read].
Future<ControlReview> reviewListUpdate(
  List<ControlledRules> policies,
  RuleListReader read, {
  List<TrafficRule> current = const [],
  List<TrafficRule> arriving = const [],
}) async => _reviewedOver(policies, current, arriving, {
  ...await _filesOf(policies, read),
  ...await readRuleListFiles([...current, ...arriving], read),
});

Future<ControlReview> _reviewedOver(
  List<ControlledRules> policies,
  List<TrafficRule> current,
  List<TrafficRule> arriving,
  _ListBytes files,
) => overRuleLists(
  files,
  (lists) => reviewControlRoutes(
    policies,
    lists,
    current: current,
    arriving: arriving,
  ),
);

/// [current] and [arriving] are the rules of the category before and after the
/// update.
ControlReview reviewControlRoutes(
  List<ControlledRules> policies,
  RuleListLookup lists, {
  List<TrafficRule> current = const [],
  List<TrafficRule> arriving = const [],
}) {
  final before = _entriesOf(current, lists);
  final after = _entriesOf(arriving, lists);
  return (
    checks: _judgeControlRoutes(policies, lists),
    change: (
      before: before.length,
      after: after.length,
      added: after.difference(before).length,
      removed: before.difference(after).length,
    ),
  );
}

Future<_ListBytes> _filesOf(
  List<ControlledRules> policies,
  RuleListReader read,
) => readRuleListFiles([
  for (final policy in policies)
    if (policy.routes.isNotEmpty) ...[
      ...policy.before.rules,
      ...policy.after.rules,
    ],
], read);

Set<(RuleKind, String, RuleDirection, FlowCondition?)> _entriesOf(
  List<TrafficRule> rules,
  RuleListLookup lists,
) => {
  for (final TrafficRule(:kind, :value, :direction, :flow) in rules)
    if (kind != RuleKind.list)
      (kind, value, direction, flow)
    else if (lists(value) case final index?) ...[
      for (final zone in index.zones) (RuleKind.zone, zone, direction, null),
      for (final name in index.names) (RuleKind.domain, name, direction, null),
    ],
};

/// Every control name of [policies], in their order.
List<ControlCheck> _judgeControlRoutes(
  List<ControlledRules> policies,
  RuleListLookup lists,
) {
  final inside = _InsideZones(lists);
  return [
    for (final policy in policies)
      for (final MapEntry(key: name, value: expected) in policy.routes.entries)
        _judge(policy, name, expected, lists, inside),
  ];
}

ControlCheck _judge(
  ControlledRules policy,
  String name,
  RuleDirection expected,
  RuleListLookup lists,
  _InsideZones inside,
) {
  final before = _controlVerdict(policy.before, name, lists);
  final after = _controlVerdict(policy.after, name, lists);
  final zone = zoneOfFavorite(name);
  if (zone != null && before.way == expected && after.way == expected) {
    final stray = _strayIn(zone, policy, expected, lists, inside);
    if (stray != null) {
      return ControlCheck(
        profileId: policy.profileId,
        name: name,
        expected: expected,
        before: before,
        after: stray.verdict,
        stray: stray.name,
      );
    }
  }
  return ControlCheck(
    profileId: policy.profileId,
    name: name,
    expected: expected,
    before: before,
    after: after,
  );
}

/// The first name or zone inside [zone] the update sends elsewhere. An
/// exception that was there before the update is the user's own.
({String name, ControlVerdict verdict})? _strayIn(
  String zone,
  ControlledRules policy,
  RuleDirection expected,
  RuleListLookup lists,
  _InsideZones inside,
) {
  final known = inside.elsewhere(zone, policy.before.rules, expected);
  final before = _about(zone, policy.before);
  final after = _about(zone, policy.after);
  for (final entry in inside.elsewhere(zone, policy.after.rules, expected)) {
    if (known.contains(entry)) continue;
    final name = entry.zone ? '*.${entry.value}' : entry.value;
    final verdict = _controlVerdict(after, name, lists);
    if (verdict.way == null || verdict.way == expected) continue;
    if (_controlVerdict(before, name, lists).way != expected) continue;
    return (name: name, verdict: verdict);
  }
  return null;
}

/// [acting] without the rules about names that share nothing with [zone], which
/// each entry inside it would otherwise be held against.
ActingRules _about(String zone, ActingRules acting) {
  bool related(TrafficRule rule) =>
      (rule.kind != RuleKind.domain && rule.kind != RuleKind.zone) ||
      _holds(zone, rule.value) ||
      _holds(rule.value, zone);
  return ActingRules(
    rules: [...acting.rules.where(related)],
    directions: [...acting.directions.where(related)],
    otherwise: acting.otherwise,
  );
}

bool _holds(String zone, String name) =>
    name == zone || name.endsWith('.$zone');

/// The entries of the lists inside a zone, read once for every policy that
/// names the list.
final class _InsideZones {
  _InsideZones(this._lists);

  final RuleListLookup _lists;
  final Map<(String, String), Set<RuleListEntry>> _entries = {};

  /// What [rules] spell out inside [zone] going any other way than [expected].
  Set<RuleListEntry> elsewhere(
    String zone,
    List<TrafficRule> rules,
    RuleDirection expected,
  ) => {
    for (final rule in rules)
      if (rule.flow == null && _wayOf(rule.direction) != expected)
        ...switch (rule.kind) {
          RuleKind.list => _ofList(rule.value, zone),
          RuleKind.domain when _holds(zone, rule.value) => [
            (value: rule.value, zone: false),
          ],
          RuleKind.zone when rule.value.endsWith('.$zone') => [
            (value: rule.value, zone: true),
          ],
          _ => const <RuleListEntry>[],
        },
  };

  Set<RuleListEntry> _ofList(String digest, String zone) =>
      _entries.putIfAbsent((digest, zone), () {
        final index = _lists(digest);
        if (index == null) return const {};
        final below = '.$zone';
        return {
          for (final name in index.names)
            if (name.endsWith(below) || name == zone)
              (value: name, zone: false),
          for (final inner in index.zones)
            if (inner.endsWith(below)) (value: inner, zone: true),
        };
      });
}

RuleDirection _wayOf(RuleDirection direction) =>
    direction.withoutTheBypass(enabled: false);

/// Where [name] goes by the rules alone, with no answer wherever an engine, a
/// resolver or a part of the flows would have the last word.
ControlVerdict _controlVerdict(
  ActingRules acting,
  String name,
  RuleListLookup lists,
) {
  final FavoriteVerdict(:direction, :rule, :entry, :unchecked) =
      favoriteVerdict(acting, name, lists: lists);
  final settled =
      unchecked == null &&
      !(rule == null && acting.rules.any(_byCountry)) &&
      !acting.directions.any((own) => identical(own, rule)) &&
      !(rule?.kind == RuleKind.regex && zoneOfFavorite(name) != null) &&
      !_someFlowsElsewhere(acting.rules, name, rule, lists);
  return ControlVerdict(
    way: settled ? _wayOf(direction) : null,
    rule: rule,
    entry: entry,
  );
}

bool _byCountry(TrafficRule rule) => rule.kind == RuleKind.geoip;

/// Whether a rule with a condition is at least as exact about [name] as
/// [deciding], so that only some of its flows follow the verdict.
bool _someFlowsElsewhere(
  List<TrafficRule> rules,
  String name,
  TrafficRule? deciding,
  RuleListLookup lists,
) {
  final address = favoriteIsAddress(name);
  final exactness = switch (deciding) {
    null => -1,
    TrafficRule(kind: RuleKind.ip, :final value) => _prefixOf(value),
    TrafficRule(kind: RuleKind.list, :final value) =>
      lists(value)?.specificityOf(name) ?? -1,
    TrafficRule(kind: RuleKind.domain || RuleKind.zone) =>
      deciding.nameSpecificity,
    _ => -1,
  };
  return rules.any(
    (rule) =>
        rule.flow != null &&
        switch (rule.kind) {
          RuleKind.ip =>
            address &&
                _prefixOf(rule.value) >= exactness &&
                cidrContains(rule.value, name),
          RuleKind.domain || RuleKind.zone =>
            !address &&
                rule.nameSpecificity >= exactness &&
                ruleMatchesName(rule, name),
          RuleKind.regex =>
            !address && exactness < 0 && ruleMatchesName(rule, name),
          RuleKind.geoip || RuleKind.geosite || RuleKind.list => exactness < 0,
        },
  );
}

int _prefixOf(String cidr) => int.tryParse(cidr.split('/').last) ?? -1;
