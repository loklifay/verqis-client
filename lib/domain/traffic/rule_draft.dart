import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/text/punycode.dart';
import 'traffic_policy.dart';
import 'traffic_policy_edits.dart';
import 'traffic_rule.dart';

/// A change to many of the device's rules at once, shown as a draft before it
/// is stored. Applied to the policy as it stands at the write, so an edit made
/// while the draft was open is kept.
@immutable
sealed class RuleEdit {
  const RuleEdit();

  TrafficPolicy applyTo(TrafficPolicy policy);

  /// What the edit brings that was not acting before, for the rules it lands
  /// on.
  List<TrafficRule> incoming(TrafficPolicy policy);
}

/// [replace] drops the rules but keeps the hand-made categories. A rule already
/// there keeps its place, category, direction and switch. New rules without a
/// category of their own go under [into], which is not left empty.
final class RuleImport extends RuleEdit {
  const RuleImport(this.rules, {required this.replace, this.into});

  final List<TrafficRule> rules;
  final bool replace;
  final RuleGroup? into;

  @override
  TrafficPolicy applyTo(TrafficPolicy policy) {
    var updated = replace ? policy.copyWith(rules: const []) : policy;
    final into = this.into;
    final arriving = into == null
        ? rules
        : TrafficPolicy(rules: rules).filedUnder(into).rules;
    if (into != null) updated = updated.withGroup(into);
    final present = updated.rules.toSet();
    updated = updated.copyWith(
      rules: [
        ...updated.rules,
        for (final rule in arriving)
          if (present.add(rule)) rule,
      ],
    );
    if (into != null && updated.rulesOf(into.id).isEmpty) {
      updated = updated.withoutGroup(into.id);
    }
    return updated;
  }

  @override
  List<TrafficRule> incoming(TrafficPolicy policy) => rules;
}

final class GroupRemoval extends RuleEdit {
  const GroupRemoval(this.groupId);

  final String groupId;

  @override
  TrafficPolicy applyTo(TrafficPolicy policy) => policy.withoutGroup(groupId);

  @override
  List<TrafficRule> incoming(TrafficPolicy policy) => const [];
}

/// The rules of [rules] still there sent one way, each in its place and category.
final class RuleRedirect extends RuleEdit {
  const RuleRedirect(this.rules, this.direction);

  final Set<TrafficRule> rules;
  final RuleDirection direction;

  @override
  TrafficPolicy applyTo(TrafficPolicy policy) => policy.copyWith(
    rules: [
      for (final rule in policy.rules)
        rules.contains(rule)
            ? rule.copyWith(
                direction: direction,
                clearSelector: direction != RuleDirection.tunnel,
              )
            : rule,
    ],
  );

  @override
  List<TrafficRule> incoming(TrafficPolicy policy) => const [];
}

/// An address in its canonical spelling, a name in punycode or a zone as `*.`
/// before its name, null for anything else.
String? normalizeFavorite(String text) {
  final trimmed = text.trim();
  if (trimmed.startsWith(_zonePrefix)) {
    final zone = normalizeRuleValue(RuleKind.zone, trimmed);
    return zone == null ? null : '$_zonePrefix$zone';
  }
  if (InternetAddress.tryParse(trimmed) case final InternetAddress address) {
    return InternetAddress.fromRawAddress(address.rawAddress).address;
  }
  return normalizeRuleValue(RuleKind.domain, trimmed);
}

const String _zonePrefix = '*.';

/// The name of the zone a favorite stands for, null for a name or an address.
String? zoneOfFavorite(String favorite) => favorite.startsWith(_zonePrefix)
    ? favorite.substring(_zonePrefix.length)
    : null;

/// A favorite as people read it, its name out of punycode.
String favoriteLabel(String favorite) => switch (zoneOfFavorite(favorite)) {
  final zone? => '$_zonePrefix${toUnicodeDomain(zone)}',
  null => favoriteIsAddress(favorite) ? favorite : toUnicodeDomain(favorite),
};

bool favoriteIsAddress(String favorite) =>
    InternetAddress.tryParse(favorite) != null;

/// Readable, unique, and no more than [favoritesLimit], first kept.
List<String> acceptedFavorites(Iterable<String> entries) =>
    <String>{for (final entry in entries) ?normalizeFavorite(entry)}
        .take(favoritesLimit)
        .toList();
