import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/digest.dart';
import 'traffic_policy.dart';
import 'traffic_policy_edits.dart';
import 'traffic_rule.dart';

/// A file of a fetched list as a policy names it: [table] is what the XRay core
/// reads in its place.
typedef RuleListPart = ({
  RuleDirection direction,
  RuleListFile file,
  String? table,
});

/// What a fetch brought for a category, its names and zones already in files.
@immutable
final class RuleListSet {
  const RuleListSet({required this.lists, required this.inline});

  /// One for each direction, the list's own first.
  final List<RuleListPart> lists;

  /// What no file holds: addresses, patterns and rules with a condition.
  final List<TrafficRule> inline;

  List<RuleListFile> get files => [for (final part in lists) part.file];

  List<TrafficRule> get rules => [
    for (final (:direction, :file, :table) in lists)
      TrafficRule(
        kind: RuleKind.list,
        value: file.digest,
        direction: direction,
        table: table,
      ),
    ...inline,
  ];

  /// [policy] itself where its category [groupId] is absent or filled by hand.
  /// [fetchedAt] null keeps the moment and the failure of the last fetch.
  TrafficPolicy takenBy(
    TrafficPolicy policy,
    String groupId, {
    DateTime? fetchedAt,
  }) {
    final group = policy.groupOf(groupId);
    final source = group?.source;
    if (group == null || source == null) return policy;
    return policy.withSourceRules(
      group.copyWith(
        source: source.copyWith(
          updatedAt: fetchedAt,
          clearFailure: fetchedAt != null,
          lists: files,
        ),
      ),
      rules,
    );
  }

  /// Tells one set from another across restarts. Up to [ruleSourceMaxRules]
  /// rules are read, so it is asked off the UI isolate.
  String get digest => sha256Hex(
    utf8.encode(
      [
        for (final (:direction, :file, table: _) in lists)
          '${direction.name} ${file.digest}',
        for (final rule in inline)
          '${rule.direction.name} ${rule.kind.name} ${rule.value} '
              '${rule.flow ?? ''}',
      ].join('\n'),
    ),
  );
}

/// A fetched set that would turn a control route and waits for an answer, the
/// rules in force staying as they are.
@immutable
final class HeldUpdate {
  const HeldUpdate({
    required this.set,
    required this.digest,
    required this.since,
    required this.fetchedAt,
  });

  final RuleListSet set;

  /// [RuleListSet.digest], read once.
  final String digest;

  /// When the list in force was first kept back from a newer one. A fetch that
  /// is held too brings a newer [set] and leaves this moment.
  final DateTime since;

  final DateTime fetchedAt;
}

/// What the check of a category's updates remembers between the runs.
@immutable
final class ListCheck {
  const ListCheck({required this.checkedAt, this.held, this.skipped});

  /// When an answer last arrived and was not taken. The schedule counts from
  /// here, or a list held back or refused would be asked for on every tick.
  final DateTime checkedAt;

  final HeldUpdate? held;

  /// The digest of the set answered with «keep the old one».
  final String? skipped;
}
