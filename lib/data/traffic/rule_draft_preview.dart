import 'package:meta/meta.dart';

import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'rule_list_index.dart';
import 'rule_translation.dart';

/// What the draft cannot tell without the engine.
enum DraftUnchecked {
  /// A `geosite` category or a list not read here might claim the name.
  categories,

  /// A country might hold the address, and no table on the device says.
  country,
}

/// Where a favorite goes under one policy, in the order the engines decide.
@immutable
final class FavoriteVerdict {
  const FavoriteVerdict({
    required this.direction,
    this.rule,
    this.entry,
    this.unchecked,
  });

  final RuleDirection direction;

  /// Null where the default decides.
  final TrafficRule? rule;

  /// The entry of [rule] where it is a list.
  final RuleListEntry? entry;

  /// A category or a country asked after the rules, or a list not read, could
  /// still decide.
  final DraftUnchecked? unchecked;

  bool sameAs(FavoriteVerdict other) =>
      direction == other.direction &&
      rule == other.rule &&
      rule?.direction == other.rule?.direction &&
      unchecked == other.unchecked;
}

/// The rules of one policy that say where a name goes, read once for every
/// favorite.
final class ActingRules {
  ActingRules({
    required this.rules,
    required this.directions,
    required this.otherwise,
  });

  ActingRules.of(TrafficPolicy policy, {required bool resolverRulesAct})
    : rules = policy.activeRules,
      directions = resolverRulesAct ? policy.resolverDirections : const [],
      otherwise = policy.defaultDirection;

  final List<TrafficRule> rules;

  /// What the resolver rules send past the tunnel, no part of the draft.
  final List<TrafficRule> directions;
  final RuleDirection otherwise;

  late final bool hasCountries = rules.any(
    (rule) => rule.kind == RuleKind.geoip && rule.table == null,
  );

  late final bool hasCategories = rules.any(
    (rule) => rule.kind == RuleKind.geosite,
  );
}

/// [countries] holds the codes whose ranges hold an address [favorite], null
/// without a country table. A name is matched as a name, never resolved, and a
/// zone by what holds a name below it that no rule spells out.
FavoriteVerdict favoriteVerdict(
  ActingRules acting,
  String favorite, {
  Set<String>? countries,
  RuleListLookup? lists,
}) {
  if (favoriteIsAddress(favorite)) {
    final rule = ruleOfAddress(
      acting.rules,
      favorite,
      countries: countries ?? const {},
    );
    if (rule != null) {
      return FavoriteVerdict(direction: rule.direction, rule: rule);
    }
    return FavoriteVerdict(
      direction: acting.otherwise,
      unchecked: countries == null && acting.hasCountries
          ? DraftUnchecked.country
          : null,
    );
  }
  final (:rule, :unknownLists) = decideName(
    [...acting.rules, ...acting.directions],
    favorite,
    lists: lists,
  );
  if (rule != null) {
    return FavoriteVerdict(
      direction: rule.direction,
      rule: rule,
      entry: rule.kind == RuleKind.list
          ? lists?.call(rule.value)?.entryOf(favorite)
          : null,
      unchecked: unknownLists.isEmpty ? null : DraftUnchecked.categories,
    );
  }
  return FavoriteVerdict(
    direction: acting.otherwise,
    unchecked: unknownLists.isNotEmpty || acting.hasCategories
        ? DraftUnchecked.categories
        : null,
  );
}

typedef FavoriteChange = ({
  String favorite,
  FavoriteVerdict before,
  FavoriteVerdict after,
});

/// A rule the edit brings that will not act as it came: the device already
/// has one of that kind and value, in another direction or switched off, and
/// that one stays.
typedef DraftOverlap = ({TrafficRule incoming, TrafficRule existing});

@immutable
final class RuleDraftPreview {
  const RuleDraftPreview({
    required this.favorites,
    required this.diff,
    required this.dormant,
    required this.overlaps,
  });

  final List<FavoriteChange> favorites;

  /// Between the rules acting before and after, so a category switched off
  /// counts as its rules taken away.
  final RulesDiff diff;

  /// The rules sent another way while they are off, by themselves or with
  /// their category, with the earlier direction of each.
  final List<({TrafficRule rule, RuleDirection was})> dormant;
  final List<DraftOverlap> overlaps;
}

/// [after] is [edit] applied to [before], taken as given as a large import is
/// costly. [countries] by favorite address, as `geoIpCountriesOf` answers, null
/// where the device holds no country table.
RuleDraftPreview previewRuleDraft({
  required TrafficPolicy before,
  required TrafficPolicy after,
  required RuleEdit edit,
  required List<String> favorites,
  Map<String, Set<String>>? countries,
  RuleListLookup? lists,
  bool resolverRulesAct = false,
}) {
  Set<String>? countriesOf(String favorite) =>
      countries == null ? null : countries[favorite] ?? const {};

  final stored = {for (final rule in after.rules) rule: rule};
  final actingBefore = ActingRules.of(
    before,
    resolverRulesAct: resolverRulesAct,
  );
  final actingAfter = ActingRules.of(after, resolverRulesAct: resolverRulesAct);
  final awake = actingAfter.rules.toSet();
  final all = diffRules(before.rules, after.rules);
  return RuleDraftPreview(
    favorites: [
      for (final favorite in favorites)
        (
          favorite: favorite,
          before: favoriteVerdict(
            actingBefore,
            favorite,
            countries: countriesOf(favorite),
            lists: lists,
          ),
          after: favoriteVerdict(
            actingAfter,
            favorite,
            countries: countriesOf(favorite),
            lists: lists,
          ),
        ),
    ],
    diff: diffRules(actingBefore.rules, actingAfter.rules),
    dormant: [
      for (final rule in all.redirected)
        if (all.previous[rule] case final was? when !awake.contains(rule))
          (rule: rule, was: was),
    ],
    overlaps: [
      for (final rule in edit.incoming(before))
        if (stored[rule] case final TrafficRule existing
            when existing.direction != rule.direction ||
                !existing.enabled ||
                !after.isGroupEnabled(existing.groupId))
          (incoming: rule, existing: existing),
    ],
  );
}

/// The device's own countries the draft's rules name, before and after: the
/// only codes worth reading the table for.
Set<String> draftCountryCodes(TrafficPolicy before, TrafficPolicy after) => {
  for (final policy in [before, after])
    for (final rule in policy.activeRules)
      if (rule.kind == RuleKind.geoip && rule.table == null) rule.value,
};
