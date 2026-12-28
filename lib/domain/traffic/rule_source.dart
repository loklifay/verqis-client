import 'package:meta/meta.dart';

import 'rule_list.dart';
import 'traffic_rule.dart';
import '../../core/https_url.dart';

enum RuleSourceSchedule {
  daily(Duration(days: 1)),
  weekly(Duration(days: 7)),

  /// [RuleSource.isStale] answers «no» before the interval is read.
  manual(Duration.zero);

  const RuleSourceSchedule(this.interval);

  final Duration interval;
}

/// Why the last fetch brought back no list. Null means it did.
enum RuleSourceFailure {
  unreachable,

  /// Something answered and said no.
  refused,

  /// Over [ruleSourceMaxBytes], [ruleSourceMaxRules] or [ruleListMaxEntries].
  tooLarge,

  unreadable,

  /// Only for a manual fetch: at start-up such a source is skipped silently.
  notConnected;

  /// Whether the same answer would fail again, so asking sooner than the
  /// schedule says only spends traffic.
  bool get isOfContent => switch (this) {
    tooLarge || unreadable => true,
    unreachable || refused || notConnected => false,
  };
}

/// The whole of `antifilter` is about a megabyte.
const int ruleSourceMaxBytes = 8 * 1024 * 1024;

/// The policy is one encrypted document rewritten whole on every edit, so
/// this size is paid on every setting touched.
const int ruleSourceMaxRules = 20000;

/// Names and zones go to a file the engines search in place, so they are
/// bounded by the engines' memory and not by the policy.
const int ruleListMaxEntries = 300000;

/// Held by the group, not its rules, which every fetch replaces whole.
@immutable
final class RuleSource {
  const RuleSource({
    required this.url,
    required this.direction,
    this.schedule = RuleSourceSchedule.daily,
    this.viaTunnel = false,
    this.updatedAt,
    this.failure,
    this.lists = const [],
  });

  /// Always `https`, see [ruleSourceUrl].
  final String url;

  /// Lists carry no direction of their own. An AdBlock `@@` exception takes
  /// the opposite one.
  final RuleDirection direction;

  final RuleSourceSchedule schedule;

  /// Off by default, or a list added before the first connection would never
  /// arrive.
  final bool viaTunnel;

  /// Null until a list first arrives. A failed fetch leaves it unchanged, as the
  /// last good list stays in force.
  final DateTime? updatedAt;

  final RuleSourceFailure? failure;

  /// The files of the names and zones the last fetch brought, the AdBlock `@@`
  /// exceptions second.
  final List<RuleListFile> lists;

  /// [checkedAt] is when a list last arrived and was not taken.
  bool isStale(DateTime now, {DateTime? checkedAt}) {
    if (schedule == RuleSourceSchedule.manual) return false;
    final taken = updatedAt;
    final last = taken == null || (checkedAt?.isAfter(taken) ?? false)
        ? checkedAt
        : taken;
    return last == null || now.difference(last) >= schedule.interval;
  }

  /// [clearFailure] records a success, a null [failure] keeps the last one.
  RuleSource copyWith({
    RuleDirection? direction,
    RuleSourceSchedule? schedule,
    bool? viaTunnel,
    DateTime? updatedAt,
    RuleSourceFailure? failure,
    bool clearFailure = false,
    List<RuleListFile>? lists,
  }) => RuleSource(
    url: url,
    direction: direction ?? this.direction,
    schedule: schedule ?? this.schedule,
    viaTunnel: viaTunnel ?? this.viaTunnel,
    updatedAt: updatedAt ?? this.updatedAt,
    failure: clearFailure ? null : failure ?? this.failure,
    lists: lists ?? this.lists,
  );

  @override
  bool operator ==(Object other) =>
      other is RuleSource &&
      other.url == url &&
      other.direction == direction &&
      other.schedule == schedule &&
      other.viaTunnel == viaTunnel &&
      other.updatedAt == updatedAt &&
      other.failure == failure &&
      _sameLists(other.lists, lists);

  @override
  int get hashCode => Object.hash(
    url,
    direction,
    schedule,
    viaTunnel,
    updatedAt,
    failure,
    Object.hashAll(lists),
  );
}

bool _sameLists(List<RuleListFile> one, List<RuleListFile> other) {
  if (one.length != other.length) return false;
  for (var index = 0; index < one.length; index++) {
    if (one[index] != other[index]) return false;
  }
  return true;
}

/// Empty when the address is not one this app would fetch.
String ruleSourceHost(String url) => ruleSourceUrl(url)?.host ?? '';

/// `https` only: over plain HTTP anything on the way could rewrite where
/// traffic goes.
Uri? ruleSourceUrl(String value) => httpsUrl(value);
