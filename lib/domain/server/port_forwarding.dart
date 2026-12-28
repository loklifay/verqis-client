import 'package:meta/meta.dart';

const int minimumPort = 1;
const int maximumPort = 65535;

/// [both] is one rule on the screen and two on the server.
enum ForwardedProtocol {
  tcp('tcp'),
  udp('udp'),
  both('both');

  const ForwardedProtocol(this.wireName);

  final String wireName;

  List<String> get transports => switch (this) {
    ForwardedProtocol.tcp => const ['tcp'],
    ForwardedProtocol.udp => const ['udp'],
    ForwardedProtocol.both => const ['tcp', 'udp'],
  };

  static ForwardedProtocol? fromWireName(String name) {
    for (final protocol in values) {
      if (protocol.wireName == name) return protocol;
    }
    return null;
  }
}

/// A single port is a range of one.
@immutable
final class PortRange {
  const PortRange(this.from, this.to);

  const PortRange.single(int port) : from = port, to = port;

  final int from;
  final int to;

  bool get isSingle => from == to;

  int get length => to - from + 1;

  bool contains(int port) => port >= from && port <= to;

  bool overlaps(PortRange other) => from <= other.to && other.from <= to;

  String get rulePorts => isSingle ? '$from' : '$from:$to';

  /// `iptables --to-destination` wants a dash range and refuses the colon form, so
  /// one rule spells the same ports two ways.
  String get destinationPorts => isSingle ? '$from' : '$from-$to';

  @override
  String toString() => isSingle ? '$from' : '$from-$to';

  @override
  bool operator ==(Object other) =>
      other is PortRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

enum PortListProblem { empty, notANumber, outOfRange, reversed, overlapping }

/// [detail] carries the offending piece, so the field can name what to fix.
@immutable
final class PortListParse {
  const PortListParse.parsed(this.ranges) : problem = null, detail = '';

  const PortListParse.invalid(this.problem, this.detail)
    : ranges = const <PortRange>[];

  final List<PortRange> ranges;
  final PortListProblem? problem;
  final String detail;

  bool get isValid => problem == null;
}

/// Overlap is refused, not merged, or taking one away would leave the port
/// open.
PortListParse parsePortList(String input) {
  final ranges = <PortRange>[];

  for (final piece in input.split(RegExp(r'[,\s]+'))) {
    if (piece.isEmpty) continue;

    final bounds = piece.split('-');
    if (bounds.length > 2) {
      return PortListParse.invalid(PortListProblem.notANumber, piece);
    }

    final from = int.tryParse(bounds.first.trim());
    final to = int.tryParse(bounds.last.trim());
    if (from == null || to == null) {
      return PortListParse.invalid(PortListProblem.notANumber, piece);
    }
    if (from < minimumPort ||
        from > maximumPort ||
        to < minimumPort ||
        to > maximumPort) {
      return PortListParse.invalid(PortListProblem.outOfRange, piece);
    }
    if (to < from) {
      return PortListParse.invalid(PortListProblem.reversed, piece);
    }

    final range = PortRange(from, to);
    for (final existing in ranges) {
      if (existing.overlaps(range)) {
        return PortListParse.invalid(PortListProblem.overlapping, piece);
      }
    }
    ranges.add(range);
  }

  if (ranges.isEmpty) {
    return const PortListParse.invalid(PortListProblem.empty, '');
  }
  return PortListParse.parsed(ranges);
}

String formatPortList(Iterable<PortRange> ranges) => ranges.join(', ');

/// Targets an address, not a device: a reissued config changes the address and
/// leaves the rule pointing at nothing.
@immutable
final class ForwardingRule {
  const ForwardingRule({
    required this.id,
    required this.name,
    required this.ports,
    required this.protocol,
    required this.targetAddress,
    required this.createdAt,
  });

  final String id;
  final String name;
  final List<PortRange> ports;
  final ForwardedProtocol protocol;
  final String targetAddress;
  final DateTime createdAt;

  /// Said out loud before the rule is applied.
  int get portCount =>
      ports.fold(0, (total, range) => total + range.length) *
      protocol.transports.length;

  bool overlaps(ForwardingRule other) {
    if (protocol != ForwardedProtocol.both &&
        other.protocol != ForwardedProtocol.both &&
        protocol != other.protocol) {
      return false;
    }
    for (final range in ports) {
      for (final theirs in other.ports) {
        if (range.overlaps(theirs)) return true;
      }
    }
    return false;
  }

  ForwardingRule copyWith({String? name, String? targetAddress}) =>
      ForwardingRule(
        id: id,
        name: name ?? this.name,
        ports: ports,
        protocol: protocol,
        targetAddress: targetAddress ?? this.targetAddress,
        createdAt: createdAt,
      );
}

/// Zero: as many ports of the pool as are free.
const int unlimitedPorts = 0;

/// The owner's rules, the pool devices holding a key take ports from
/// themselves, and which addresses may, each with its limit.
@immutable
final class PortForwarding {
  const PortForwarding({
    this.rules = const [],
    this.pool = const [],
    this.grants = const {},
  });

  final List<ForwardingRule> rules;
  final List<PortRange> pool;

  /// Address inside the tunnel to the most distinct port numbers it may hold.
  final Map<String, int> grants;

  bool get isEmpty => rules.isEmpty && pool.isEmpty;

  PortForwarding copyWith({
    List<ForwardingRule>? rules,
    List<PortRange>? pool,
    Map<String, int>? grants,
  }) => PortForwarding(
    rules: rules ?? this.rules,
    pool: pool ?? this.pool,
    grants: grants ?? this.grants,
  );

  List<ForwardingRule> rulesTo(Iterable<String> addresses) => [
    for (final rule in rules)
      if (addresses.contains(rule.targetAddress)) rule,
  ];

  bool reaches(Iterable<String> addresses) =>
      rulesTo(addresses).isNotEmpty || addresses.any(grants.containsKey);

  /// What stays once nobody holds [addresses].
  PortForwarding without(Iterable<String> addresses) =>
      granting(addresses, null).copyWith(
        rules: [
          for (final rule in rules)
            if (!addresses.contains(rule.targetAddress)) rule,
        ],
      );

  /// Granting needs a pool to take from, [limit] null revokes.
  PortForwarding granting(Iterable<String> addresses, int? limit) => copyWith(
    grants: {
      for (final MapEntry(:key, :value) in grants.entries)
        if (!addresses.contains(key)) key: value,
      if (limit != null)
        for (final address in addresses) address: limit,
    },
  );
}

/// The first range of [ranges] that takes in the server's SSH port, which no
/// rule or pool may claim even while the port checks report it free.
PortRange? claimingSshPort(Iterable<PortRange> ranges, int sshPort) {
  for (final range in ranges) {
    if (range.contains(sshPort)) return range;
  }
  return null;
}
