import 'dart:isolate';

import '../../core/result.dart';
import '../../domain/traffic/held_update.dart';
import '../../domain/traffic/rule_source.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'rule_list_format.dart';
import 'site_list_codec.dart';

/// One file of a fetched list: its names and zones going one way.
typedef SourceListPart = ({RuleDirection direction, RuleListWrite write});

/// A fetched list as it is kept: a file for each direction, the list's own
/// first, and what no file holds as rules of the category.
typedef SourceLists = ({List<SourceListPart> lists, List<TrafficRule> inline});

/// [lists] as a policy names them, without the bytes of the files.
RuleListSet ruleListSetOf(SourceLists lists) => RuleListSet(
  lists: [
    for (final (:direction, :write) in lists.lists)
      (direction: direction, file: write.description, table: write.tableDigest),
  ],
  inline: lists.inline,
);

/// A name or a zone with no condition, which a list file can hold.
bool goesIntoListFile(TrafficRule rule) =>
    rule.flow == null &&
    switch (rule.kind) {
      RuleKind.domain || RuleKind.zone => true,
      RuleKind.ip ||
      RuleKind.regex ||
      RuleKind.geoip ||
      RuleKind.geosite ||
      RuleKind.list => false,
    };

/// Null when [rules] fit their files and the policy.
RuleSourceFailure? sourceSizeFailure(Iterable<TrafficRule> rules) {
  var listed = 0;
  var inline = 0;
  for (final rule in rules) {
    if (goesIntoListFile(rule)) {
      listed++;
    } else {
      inline++;
    }
  }
  return listed > ruleListMaxEntries || inline > ruleSourceMaxRules
      ? RuleSourceFailure.tooLarge
      : null;
}

SourceLists splitSourceRules(
  Iterable<TrafficRule> rules,
  RuleDirection direction,
) {
  final names = <RuleDirection, List<String>>{};
  final zones = <RuleDirection, List<String>>{};
  final inline = <TrafficRule>[];
  for (final rule in rules) {
    if (!goesIntoListFile(rule)) {
      inline.add(rule);
    } else if (rule.kind == RuleKind.domain) {
      (names[rule.direction] ??= []).add(rule.value);
    } else {
      (zones[rule.direction] ??= []).add(rule.value);
    }
  }
  return (
    lists: [
      for (final way in {direction, ...RuleDirection.values})
        if (names.containsKey(way) || zones.containsKey(way))
          (
            direction: way,
            write: writeRuleList(
              names: names[way] ?? const [],
              zones: zones[way] ?? const [],
            ),
          ),
    ],
    inline: inline,
  );
}

typedef SourceRead = ({SourceLists? lists, RuleSourceFailure? failure});

/// Read, checked and split on another isolate: 300 000 lines would hold the
/// UI isolate for half a second.
Future<SourceRead> readSourceLists(
  String body, {
  required RuleDirection direction,
}) => Isolate.run(() async {
  final read = await readSiteList(body, direction: direction);
  final rules = switch (read) {
    Success(:final value) => value.rules,
    Failure() => const <TrafficRule>[],
  };
  // Nothing readable is a failure, or the category would silently empty.
  if (rules.isEmpty) {
    return (lists: null, failure: RuleSourceFailure.unreadable);
  }
  if (sourceSizeFailure(rules) case final failure?) {
    return (lists: null, failure: failure);
  }
  return (lists: splitSourceRules(rules, direction), failure: null);
});
