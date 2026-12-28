import 'dart:isolate';
import 'dart:typed_data';

import '../../core/digest.dart';
import '../../core/logging/app_logger.dart';
import '../../core/text/punycode.dart';
import '../../domain/traffic/rule_list.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'rule_list_format.dart';

const AppLogger _logger = AppLogger('rules');

/// The bytes of the list file named by a digest, null where none is kept.
typedef RuleListReader = Future<Uint8List?> Function(String digest);

/// Checked and parsed off the UI isolate: a file of 300 000 entries takes about
/// half a second. Null for a file missing, malformed or not the one named.
Future<RuleListIndex?> loadRuleListIndex(
  RuleListReader read,
  String digest,
) async {
  final bytes = await read(digest);
  if (bytes == null) return null;
  final index = await Isolate.run(() => _checkedRuleList(bytes, digest));
  if (index == null) _logger.warning(_misnamedFile);
  return index;
}

const String _misnamedFile = 'A rule list file is not the one named';

RuleListIndex? _checkedRuleList(Uint8List bytes, String digest) =>
    sha256Hex(bytes) == digest ? parseRuleList(bytes) : null;

/// An entry of a list file. A zone holds the name and every name below it.
typedef RuleListEntry = ({String value, bool zone});

/// The first entries holding a query, and how many hold it in all.
typedef RuleListMatches = ({List<RuleListEntry> entries, int total});

/// Off the UI isolate: every query reads all 300 000 entries.
Future<RuleListMatches> searchRuleList(
  RuleListIndex index,
  String query, {
  int limit = ruleListMatchLimit,
}) => Isolate.run(() => matchRuleList(index, query, limit: limit));

const int ruleListMatchLimit = 200;

/// Zones first, in the order of the file. An empty [query] holds every entry,
/// and a query in Unicode is matched by its punycode.
RuleListMatches matchRuleList(
  RuleListIndex index,
  String query, {
  int limit = ruleListMatchLimit,
}) {
  final needle = _needleOf(query);
  final entries = <RuleListEntry>[];
  var total = 0;
  void scan(Iterable<String> values, {required bool zone}) {
    for (final value in values) {
      if (!value.contains(needle)) continue;
      total++;
      if (entries.length < limit) entries.add((value: value, zone: zone));
    }
  }

  scan(index.zones, zone: true);
  scan(index.names, zone: false);
  return (entries: entries, total: total);
}

String _needleOf(String query) {
  var needle = query.trim().toLowerCase();
  if (needle.startsWith('*.')) needle = needle.substring(2);
  if (needle.codeUnits.every((unit) => unit < 0x80)) return needle;
  return toAsciiDomain(needle) ?? needle;
}

/// The bytes of the lists among [rules] by digest, unchecked. A list with no
/// file here is left out.
Future<Map<String, Uint8List>> readRuleListFiles(
  Iterable<TrafficRule> rules,
  RuleListReader read,
) async {
  final digests = {
    for (final rule in rules)
      if (rule.kind == RuleKind.list) rule.value,
  };
  return {for (final digest in digests) digest: ?await read(digest)};
}

/// [rules] with each list in place of its names and zones, as rules of its
/// direction, switch and category, for a format that knows no lists. A list
/// whose file does not read stays as it is.
Future<List<TrafficRule>> expandRuleLists(
  List<TrafficRule> rules,
  RuleListReader read,
) async {
  final files = await readRuleListFiles(rules, read);
  if (files.isEmpty) return rules;
  return overExpandedRules(rules, files, (expanded) => expanded.toList());
}

/// The answer of [work] over [rules] with the lists of [files] expanded. Both
/// run off the UI isolate, so the entries never cross to this one.
Future<R> overExpandedRules<R>(
  List<TrafficRule> rules,
  Map<String, Uint8List> files,
  R Function(Iterable<TrafficRule> expanded) work,
) async {
  final (:answer, :misnamed) = await Isolate.run(() {
    final indexes = <String, RuleListIndex>{
      for (final MapEntry(key: digest, value: bytes) in files.entries)
        digest: ?_checkedRuleList(bytes, digest),
    };
    return (
      answer: work(_expanded(rules, indexes)),
      misnamed: files.length - indexes.length,
    );
  });
  if (misnamed > 0) _logger.warning(_misnamedFile);
  return answer;
}

/// The answer of [work] over the lists of [files], whose indexes are built and
/// dropped off the UI isolate. A list that does not read answers nothing.
Future<R> overRuleLists<R>(
  Map<String, Uint8List> files,
  R Function(RuleListLookup lists) work,
) => Isolate.run(() {
  final indexes = <String, RuleListIndex>{
    for (final MapEntry(key: digest, value: bytes) in files.entries)
      digest: ?_checkedRuleList(bytes, digest),
  };
  return work((digest) => indexes[digest]);
});

Iterable<TrafficRule> _expanded(
  List<TrafficRule> rules,
  Map<String, RuleListIndex> indexes,
) sync* {
  for (final rule in rules) {
    final index = rule.kind == RuleKind.list ? indexes[rule.value] : null;
    if (index == null) {
      yield rule;
      continue;
    }
    for (final zone in index.zones) {
      yield _entryRule(rule, RuleKind.zone, zone);
    }
    for (final name in index.names) {
      yield _entryRule(rule, RuleKind.domain, name);
    }
  }
}

TrafficRule _entryRule(TrafficRule list, RuleKind kind, String value) =>
    TrafficRule(
      kind: kind,
      value: value,
      direction: list.direction,
      enabled: list.enabled,
      groupId: list.groupId,
    );
