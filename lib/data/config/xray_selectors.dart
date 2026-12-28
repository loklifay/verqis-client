import 'package:meta/meta.dart';

import 'json_read.dart';

/// What one selector's tag leads to in a session's document. The tag stays
/// while the person moves a manual selector between servers, direct and block,
/// so the running core swaps the outbound instead of starting over.
@immutable
sealed class SelectorExit {
  const SelectorExit();
}

/// One server's outbound, its own tag replaced.
final class SelectorThrough extends SelectorExit {
  const SelectorThrough(this.outbound, {this.namesOnDevice = false});

  final Map<String, Object?> outbound;

  /// The server's exit stalls on the names it is handed.
  final bool namesOnDevice;
}

/// The core's balancer among [members] by the delay to [probeUrl].
final class SelectorBalanced extends SelectorExit {
  const SelectorBalanced(this.members, {required this.probeUrl});

  final List<SelectorThrough> members;
  final String probeUrl;
}

final class SelectorDirect extends SelectorExit {
  const SelectorDirect();
}

final class SelectorBlock extends SelectorExit {
  const SelectorBlock();
}

const String _prefix = 'sel-';

/// Marks the outbounds, balancers and observatory laid here: an imported
/// document may name its own the same way.
const String _selectorMarker = 'amnezia-selector';

bool isSelectorAddition(Object? section) =>
    section is Map && section[_selectorMarker] == true;

/// The tag of each selector of [ids] in a document whose own outbounds hold
/// [taken]. Steady for one document, as a swap goes by the tag.
Map<String, String> selectorTags(Iterable<String> ids, Set<String> taken) => {
  for (final id in ids) id: _freeTag('$_prefix$id', taken),
};

/// No taken tag starts with it, so none reads as a member of its balancer.
String _freeTag(String wanted, Set<String> taken) {
  var tag = wanted;
  for (var copy = 2; taken.any((other) => other.startsWith(tag)); copy++) {
    tag = '$wanted~$copy';
  }
  return tag;
}

/// A balancer reads its selector as a tag prefix, so the members carry one the
/// selector's own tag cannot start.
String _memberPrefix(String tag) => '$tag-';

/// The burst observatory a balanced selector's core asks, never more often:
/// each probe wakes the modem for every member.
const String _selectorProbeInterval = '1m';

/// The servers [exits] lead to, a balanced one's members each.
Iterable<SelectorThrough> selectorServers(Iterable<SelectorExit> exits) =>
    exits.expand(
      (exit) => switch (exit) {
        SelectorThrough() => [exit],
        SelectorBalanced(:final members) => members,
        SelectorDirect() || SelectorBlock() => const [],
      },
    );

/// One outbound per selector of [exits], keyed by tag, or one per member of a
/// balanced one. [outboundOf] prepares each server's.
List<Map<String, Object?>> selectorOutbounds(
  Map<String, SelectorExit> exits,
  Map<String, Object?> Function(SelectorThrough server) outboundOf,
) => [
  for (final MapEntry(key: tag, value: exit) in exits.entries)
    for (final outbound in switch (exit) {
      SelectorThrough() => [
        {...outboundOf(exit), 'tag': tag},
      ],
      SelectorBalanced(:final members) => [
        for (final (index, member) in members.indexed)
          {...outboundOf(member), 'tag': '${_memberPrefix(tag)}$index'},
      ],
      SelectorDirect() => [
        <String, Object?>{'protocol': 'freedom', 'tag': tag},
      ],
      SelectorBlock() => [
        <String, Object?>{'protocol': 'blackhole', 'tag': tag},
      ],
    })
      {...outbound, _selectorMarker: true},
];

/// A rule pointing at a balanced selector's tag goes to its balancer instead.
Map<String, Object?> throughSelectorBalancer(
  Map<String, Object?> rule,
  Map<String, SelectorExit> exits,
) {
  final tag = readString(rule, 'outboundTag');
  if (exits[tag] is! SelectorBalanced) return rule;
  return {
    for (final MapEntry(:key, :value) in rule.entries)
      if (key != 'outboundTag') key: value,
    'balancerTag': tag,
  };
}

/// The balancers of the balanced selectors and the one observatory they share,
/// which probes [SelectorBalanced.probeUrl] of the first: the core keeps one.
({List<Map<String, Object?>> balancers, Map<String, Object?>? observatory})
selectorBalancers(Map<String, SelectorExit> exits) {
  final balanced = [
    for (final MapEntry(key: tag, value: exit) in exits.entries)
      if (exit is SelectorBalanced && exit.members.isNotEmpty) (tag, exit),
  ];
  if (balanced.isEmpty) return (balancers: const [], observatory: null);
  return (
    balancers: [
      for (final (tag, _) in balanced)
        <String, Object?>{
          'tag': tag,
          'selector': <String>[_memberPrefix(tag)],
          'strategy': <String, Object?>{'type': 'leastPing'},
          _selectorMarker: true,
        },
    ],
    observatory: <String, Object?>{
      'subjectSelector': <String>[
        for (final (tag, _) in balanced) _memberPrefix(tag),
      ],
      'pingConfig': <String, Object?>{
        'destination': balanced.first.$2.probeUrl,
        'interval': _selectorProbeInterval,
        'sampling': 2,
        'timeout': '5s',
      },
      _selectorMarker: true,
    },
  );
}
