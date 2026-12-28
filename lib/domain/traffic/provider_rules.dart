import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/ip/subnet.dart';
import '../../core/result.dart';
import 'traffic_policy.dart';
import 'traffic_rule.dart';

/// What a provider's set carried that is not applied, named on the screen
/// where the version is accepted.
enum ProviderRulesIgnored {
  /// Happ's links to tables, published without a digest to check them by.
  geoTables,

  /// Happ's resolvers: the device's DNS settings stay in force.
  dns,

  /// Happ's `DomainStrategy`, `FakeDNS` and `GlobalProxy`.
  engineSettings,
}

/// Why a provider's set was not offered at all.
enum ProviderRulesRefusalReason {
  unreadable,

  /// A whole XRay or sing-box document rather than a set.
  foreignFormat,
  unsupportedVersion,

  /// A rule this format cannot say, [ProviderRulesRefusal.value] names it.
  badRule,

  /// Bypass with DPI reshaping depends on the device's DPI settings.
  dpiDirection,

  /// A `geo` entry this format cannot take, [ProviderRulesRefusal.value] names
  /// its set.
  badTable,

  /// A table that is not the one its digest names, or not a table at all.
  tableMismatch,

  /// A table that did not arrive. The next update asks again.
  tableUnreachable,

  /// A table the desktop service could not be handed in one request.
  tableTooLarge;

  /// Whether the same version would be refused again after the same download.
  bool get isOfTable => switch (this) {
    tableMismatch || tableTooLarge => true,
    unreadable ||
    foreignFormat ||
    unsupportedVersion ||
    badRule ||
    dpiDirection ||
    badTable ||
    tableUnreachable => false,
  };
}

/// A version refused for a table that arrived, so its updates do not download
/// tens of megabytes again for the same answer.
typedef RefusedRuleSet = ({String version, DateTime at});

/// How long [RefusedRuleSet] holds, unless a person asks.
const Duration refusedRuleSetHolds = Duration(days: 7);

@immutable
final class ProviderRulesRefusal {
  const ProviderRulesRefusal(this.reason, {this.value});

  final ProviderRulesRefusalReason reason;
  final String? value;

  @override
  bool operator ==(Object other) =>
      other is ProviderRulesRefusal &&
      other.reason == reason &&
      other.value == value;

  @override
  int get hashCode => Object.hash(reason, value);
}

/// A table of the provider's own, which answers its set's rules of [kind] in
/// place of the device's.
@immutable
final class ProviderGeoTable {
  const ProviderGeoTable({
    required this.kind,
    required this.url,
    required this.sha256,
    this.digest,
  });

  /// [RuleKind.geoip] or [RuleKind.geosite].
  final RuleKind kind;
  final Uri url;

  /// What the provider published for the whole file.
  final String sha256;

  /// Of the copy cut down to the set's codes and held here. Null until the
  /// table has arrived.
  final String? digest;

  ProviderGeoTable held(String digest) =>
      ProviderGeoTable(kind: kind, url: url, sha256: sha256, digest: digest);

  ProviderGeoTable at(Uri url) =>
      ProviderGeoTable(kind: kind, url: url, sha256: sha256, digest: digest);

  @override
  bool operator ==(Object other) =>
      other is ProviderGeoTable &&
      other.kind == kind &&
      other.url == url &&
      other.sha256 == sha256 &&
      other.digest == digest;

  @override
  int get hashCode => Object.hash(kind, url, sha256, digest);
}

/// A rule set a subscription provider publishes, as it was read.
@immutable
final class ProviderRuleSet {
  const ProviderRuleSet({
    required this.rules,
    this.ignored = const {},
    this.tables = const [],
    this.absent = const {},
  });

  /// Those of a kind [tables] answer name their table once it has arrived.
  final List<TrafficRule> rules;
  final Set<ProviderRulesIgnored> ignored;
  final List<ProviderGeoTable> tables;

  /// Rules naming a code their table does not carry: the core refuses a whole
  /// config over one such set.
  final Set<TrafficRule> absent;

  ProviderGeoTable? tableFor(RuleKind kind) {
    for (final table in tables) {
      if (table.kind == kind) return table;
    }
    return null;
  }

  /// Every table has arrived, or none was named.
  bool get whole => tables.every((table) => table.digest != null);

  ProviderRuleSet copyWith({Set<ProviderRulesIgnored>? ignored}) =>
      ProviderRuleSet(
        rules: rules,
        ignored: ignored ?? this.ignored,
        tables: tables,
        absent: absent,
      );

  /// With its tables arrived: each rule of a kind they answer names its own.
  ProviderRuleSet over(
    List<ProviderGeoTable> held, {
    Set<TrafficRule> absent = const {},
  }) {
    final digests = {for (final table in held) table.kind: table.digest};
    return ProviderRuleSet(
      rules: [
        for (final rule in rules)
          if (digests[rule.kind] case final String digest)
            rule.copyWith(table: digest)
          else
            rule,
      ],
      ignored: ignored,
      tables: held,
      absent: absent,
    );
  }

  /// Whether an address or a name may go another way than under [other] by the
  /// order alone: the earliest matching expression or set of a table acts.
  bool reordersFrom(ProviderRuleSet other) {
    final directions = {for (final rule in rules) rule: rule.direction};
    final earlier = {for (final rule in other.rules) rule: rule.direction};
    Map<TrafficRule, int> runs(List<TrafficRule> all, RuleKind kind) => _runsOf(
      all.where(
        (rule) =>
            rule.kind == kind &&
            directions[rule] == rule.direction &&
            earlier[rule] == rule.direction,
      ),
    );
    return const [RuleKind.regex, RuleKind.geosite, RuleKind.geoip].any((kind) {
      final before = runs(other.rules, kind);
      return runs(
        rules,
        kind,
      ).entries.any((entry) => before[entry.key] != entry.value);
    });
  }

  /// The place of each rule among the stretches of one direction, within which
  /// the order acts on nothing.
  static Map<TrafficRule, int> _runsOf(Iterable<TrafficRule> rules) {
    final runs = <TrafficRule, int>{};
    RuleDirection? direction;
    var run = 0;
    for (final rule in rules) {
      if (rule.direction != direction) run++;
      direction = rule.direction;
      runs[rule] = run;
    }
    return runs;
  }

  /// The same rules in the same directions, over the same published tables. The
  /// order counts where [reordersFrom] says it acts.
  bool sameRulesAs(ProviderRuleSet other) {
    if (rules.length != other.rules.length) return false;
    if (tables.length != other.tables.length) return false;
    for (final table in tables) {
      if (other.tableFor(table.kind)?.sha256 != table.sha256) return false;
    }
    final directions = {for (final rule in rules) rule: rule.direction};
    return other.rules.every((rule) => directions[rule] == rule.direction) &&
        !reordersFrom(other);
  }

  /// [sameRulesAs], with each table fetched from the same address.
  bool sameVersionAs(ProviderRuleSet other) =>
      sameRulesAs(other) &&
      tables.every((table) => other.tableFor(table.kind)?.url == table.url);

  /// Each table where [published] now puts it. What it holds, checked by its
  /// digest, stays.
  ProviderRuleSet fetchedAs(ProviderRuleSet published) => ProviderRuleSet(
    rules: rules,
    ignored: ignored,
    tables: [
      for (final table in tables)
        table.at(published.tableFor(table.kind)?.url ?? table.url),
    ],
    absent: absent,
  );
}

/// One subscription's set as this device holds it. [accepted] is what acts,
/// [received] is a newer version waiting for the person, unless [declined].
@immutable
final class ProviderRulesState {
  const ProviderRulesState({
    this.accepted,
    this.enabled = true,
    this.received,
    this.declined = false,
    this.refusal,
    this.refused,
  });

  static const ProviderRulesState none = ProviderRulesState();

  final ProviderRuleSet? accepted;

  /// The set's own switch, apart from the device's rules switch.
  final bool enabled;
  final ProviderRuleSet? received;
  final bool declined;

  /// Why the last version the provider offered was not taken.
  final ProviderRulesRefusal? refusal;

  /// The version [refusal] speaks of, where a table of its own is the reason.
  final RefusedRuleSet? refused;

  bool holdsBack(String version, DateTime now) => switch (refused) {
    final refused? =>
      refused.version == version &&
          now.difference(refused.at) < refusedRuleSetHolds,
    null => false,
  };

  ProviderRuleSet? get waiting => declined ? null : received;

  /// Accepted and switched on, whatever its rules. A session on a server
  /// marked with it is refused rather than raised without it.
  bool get isOn => enabled && accepted != null;

  /// The rules that act on a session through this subscription's servers.
  List<TrafficRule> get inForce {
    final set = accepted;
    if (!enabled || set == null) return const [];
    return [
      for (final rule in set.rules)
        if (!set.absent.contains(rule)) rule,
    ];
  }

  ProviderRulesState copyWith({
    ProviderRuleSet? accepted,
    bool clearAccepted = false,
    bool? enabled,
    ProviderRuleSet? received,
    bool clearReceived = false,
    bool? declined,
    ProviderRulesRefusal? refusal,
    RefusedRuleSet? refused,
    bool clearRefusal = false,
  }) => ProviderRulesState(
    accepted: clearAccepted ? null : accepted ?? this.accepted,
    enabled: enabled ?? this.enabled,
    received: clearReceived ? null : received ?? this.received,
    declined: declined ?? this.declined,
    refusal: clearRefusal ? null : refusal ?? this.refusal,
    refused: clearRefusal || refusal != null ? refused : this.refused,
  );
}

/// Why a rule of the set does not act although the person accepted it.
enum ProviderRuleSetAside {
  /// The device has a rule of the same kind and value.
  deviceRule,

  /// It falls under a rule the device blocks.
  deviceBlock,
}

/// The device's active rules against the set's: a rule of the same kind and
/// value wins, and a device block covers everything under it as well.
Map<TrafficRule, ProviderRuleSetAside> providerRulesSetAside(
  TrafficPolicy policy,
  List<TrafficRule> provider,
) {
  final device = policy.rulesInForce;
  final own = device.toSet();
  final blocks = [
    for (final rule in device)
      if (rule.direction == RuleDirection.block) rule,
  ];
  return {
    for (final rule in provider)
      if (own.contains(rule))
        rule: ProviderRuleSetAside.deviceRule
      else if (rule.direction != RuleDirection.block &&
          blocks.any((block) => _covers(block, rule)))
        rule: ProviderRuleSetAside.deviceBlock,
  };
}

/// Names and addresses only: a pattern or a set cannot be compared without
/// what it would match.
bool _covers(TrafficRule block, TrafficRule rule) =>
    switch ((block.kind, rule.kind)) {
      (RuleKind.zone, RuleKind.domain || RuleKind.zone) =>
        rule.value == block.value || rule.value.endsWith('.${block.value}'),
      (RuleKind.ip, RuleKind.ip) =>
        cidrContains(block.value, rule.value) &&
            _prefix(block.value) <= _prefix(rule.value),
      _ => false,
    };

int _prefix(String cidr) => int.tryParse(cidr.split('/').last) ?? 0;

/// A layer under the device's rules, never an edit of them. The set acts by
/// its own switch, so with the device's rules off only the set's remain, over
/// the tunnel. The default direction in force stays the device's.
TrafficPolicy withProviderRules(
  TrafficPolicy policy,
  List<TrafficRule> provider,
) {
  if (provider.isEmpty) return policy;
  final aside = providerRulesSetAside(policy, provider);
  final base = policy.underLayer;
  return base.copyWith(
    rules: [
      ...base.rules,
      for (final rule in provider)
        if (!aside.containsKey(rule)) rule.copyWith(clearGroup: true),
    ],
  );
}

/// Two lists of rules against each other, by kind and value.
@immutable
final class RulesDiff {
  const RulesDiff({
    required this.added,
    required this.removed,
    required this.redirected,
    required this.previous,
  });

  final List<TrafficRule> added;
  final List<TrafficRule> removed;

  /// In the new direction, the earlier one is in [previous].
  final List<TrafficRule> redirected;

  /// The earlier direction of every rule the earlier list had.
  final Map<TrafficRule, RuleDirection> previous;

  bool get isEmpty => added.isEmpty && removed.isEmpty && redirected.isEmpty;
}

/// A received version against the accepted one.
RulesDiff diffProviderRules(
  ProviderRuleSet? accepted,
  ProviderRuleSet received,
) => diffRules(accepted?.rules ?? const [], received.rules);

RulesDiff diffRules(List<TrafficRule> earlier, List<TrafficRule> later) {
  final before = {for (final rule in earlier) rule: rule.direction};
  final after = later.toSet();
  return RulesDiff(
    added: [
      for (final rule in later)
        if (!before.containsKey(rule)) rule,
    ],
    removed: [
      for (final rule in earlier)
        if (!after.contains(rule)) rule,
    ],
    redirected: [
      for (final rule in later)
        if (before[rule] case final RuleDirection was
            when was != rule.direction)
          rule,
    ],
    previous: before,
  );
}

/// Who sends a set the device takes version by version.
sealed class RuleSetOwner {
  const RuleSetOwner();

  /// A subscription keeps its bare group id, the form older stores hold.
  String get key;
}

final class SubscriptionRuleSet extends RuleSetOwner {
  const SubscriptionRuleSet(this.groupId);

  final String groupId;

  @override
  String get key => groupId;
}

/// The set the owner of a server keeps for the keys it issued.
final class ServerRuleSet extends RuleSetOwner {
  const ServerRuleSet(this.serverId);

  final String serverId;

  @override
  String get key => 'server:$serverId';
}

/// The sets a session on [serverId] is under: its server's before its
/// subscription's.
List<TrafficRule> ruleSetsInForce(
  Map<String, ProviderRulesState> states, {
  required String serverId,
  String? groupId,
}) => [
  ...?states[ServerRuleSet(serverId).key]?.inForce,
  if (groupId != null) ...?states[groupId]?.inForce,
];

/// The keys of the owners [ruleSetsInForce] answers for [serverId].
Set<String> ruleSetOwnersOf(String serverId, {String? groupId}) => {
  ServerRuleSet(serverId).key,
  if (groupId != null) SubscriptionRuleSet(groupId).key,
};

Set<String> ownersWithSetOn(Map<String, ProviderRulesState> states) => {
  for (final MapEntry(:key, :value) in states.entries)
    if (value.isOn) key,
};

/// [ruleSetsInForce], with [states] null when the accepted sets are not known
/// ([reading] while still being read). A server with an owner in [marked] is
/// then refused, as raising it would drop that owner's blocks.
Result<List<TrafficRule>> ruleSetsOfSession(
  Map<String, ProviderRulesState>? states, {
  required Set<String> marked,
  required String serverId,
  String? groupId,
  bool reading = false,
}) {
  if (states != null) {
    return Result.success(
      ruleSetsInForce(states, serverId: serverId, groupId: groupId),
    );
  }
  return ruleSetOwnersOf(serverId, groupId: groupId).any(marked.contains)
      ? Result.failure(
          ConfigFailure(
            reading
                ? ConfigFailureReason.providerRulesReading
                : ConfigFailureReason.providerRulesUnreadable,
            detail: serverId,
          ),
        )
      : const Result.success([]);
}
