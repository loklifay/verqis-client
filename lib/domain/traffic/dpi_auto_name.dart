import 'package:meta/meta.dart';

import 'traffic_rule.dart';

/// How long a climbed name stays up before it tries the rung below again. The
/// minute that sent it up may have been a bad one, and without this a name only
/// ever gets more expensive.
const Duration dpiClimbCooling = Duration(days: 1);

/// The router's `PlainRung`: a name the bypass wrote only by default, silent
/// with it, and written plain since. It is the cheapest rung and never cools.
const int dpiPlainRung = -1;

/// The router's paths of a stream, `4t` and `6t`: the only flows that learn,
/// and so the paths a name kept without one is a hint for.
const List<String> dpiStreamPaths = ['4t', '6t'];

/// The router's `SourceHint`: a rung not proved on its path or its network.
const String dpiHintSource = 'hint';

/// A name a session learned needs the bypass, with the rung of the climb it
/// needed, stored so a finished climb does not restart from the bottom.
@immutable
final class DpiAutoName {
  const DpiAutoName(
    this.name, {
    this.rung = 0,
    this.climbedAt,
    this.strategy,
    this.network,
    this.path,
    this.source,
    this.frozen = false,
  });

  /// `name\trung\tmillis\tstrategy\tnetwork\tpath\tsource\tfrozen`. A session
  /// leaves the moment and the network, which only this side knows, empty.
  /// Missing fields are empty, and no rung means rung zero.
  factory DpiAutoName.parse(String line) {
    final parts = line.split('\t');
    String? at(int index) =>
        switch (parts.length > index ? parts[index].trim() : '') {
          '' => null,
          final String field => field,
        };
    final strategy = at(3);
    final network = at(4);
    return DpiAutoName(
      parts.first.trim(),
      rung: parts.length > 1 ? int.tryParse(parts[1].trim()) ?? 0 : 0,
      climbedAt: parts.length > 2
          ? switch (int.tryParse(parts[2].trim())) {
              final int millis => DateTime.fromMillisecondsSinceEpoch(millis),
              null => null,
            }
          : null,
      strategy: strategy,
      network: network,
      path: at(5),
      source: at(6),
      frozen: at(7) == _frozenField,
    );
  }

  final String name;
  final int rung;

  /// When the name last moved to [rung], null for one that never climbed.
  final DateTime? climbedAt;

  /// The mark of the strategy [rung] stood for when the name reached it: a new
  /// probe reorders the climb, and the index alone would then name another.
  final String? strategy;

  /// The network the name climbed on, as [NetworkFingerprint] writes itself:
  /// what one network does to a handshake another may not.
  final String? network;

  /// The router's path the rung was learned on: `4t`, `6t`, `4u`, `6u`. A box
  /// cuts IPv6 where IPv4 passes, and QUIC where TLS does not. Null for a name
  /// kept before paths were told apart.
  final String? path;

  /// Where the rung came from, as the router says it: `silence`, `race`,
  /// `seed`, or [dpiHintSource] for one not proved where it is written.
  final String? source;

  /// Bodies froze on the last set of the climb: the bypass has nothing more for
  /// this name on this path.
  final bool frozen;

  /// The name and path, which one rung is learned for.
  (String, String?) get key => (name, path);

  /// This name on every stream path, as a hint, where it has no path of its
  /// own: it was learned on some path nobody wrote down.
  List<DpiAutoName> onEveryStream() => path != null
      ? [this]
      : [
          for (final stream in dpiStreamPaths)
            DpiAutoName(
              name,
              rung: rung,
              climbedAt: climbedAt,
              strategy: strategy,
              network: network,
              path: stream,
              source: dpiHintSource,
            ),
        ];

  /// Climbed on a network other than [here], unknown on either side is not.
  bool learnedElsewhere(String? here) =>
      network != null && here != null && network != here;

  String get line {
    final notes = [
      climbedAt?.millisecondsSinceEpoch.toString() ?? '',
      strategy ?? '',
      network ?? '',
      path ?? '',
      source ?? '',
      if (frozen) _frozenField,
    ];
    while (notes.isNotEmpty && notes.last.isEmpty) {
      notes.removeLast();
    }
    return [name, '$rung', ...notes].join('\t');
  }

  /// This name on a climb whose strategies are marked [marks]: on the rung its
  /// strategy now stands on, or back at the first when the climb lost it.
  DpiAutoName onClimb(List<String> marks) {
    final mark = strategy;
    if (mark == null || rung <= 0) return this;
    final at = marks.indexOf(mark);
    if (at == rung) return this;
    return at < 0
        ? DpiAutoName(name, path: path, source: source)
        : _with(rung: at, climbedAt: climbedAt, strategy: mark);
  }

  /// One rung lower once [dpiClimbCooling] has passed since the climb, marked
  /// with the strategy of that rung on a climb marked [marks]. The router moves
  /// it back up if it fails there again.
  DpiAutoName cooledAt(DateTime now, List<String> marks) {
    final at = climbedAt;
    if (rung <= 0 || at == null || now.difference(at) < dpiClimbCooling) {
      return this;
    }
    final lower = rung - 1;
    return _with(
      rung: lower,
      climbedAt: now,
      strategy: lower > 0 && lower < marks.length ? marks[lower] : null,
    );
  }

  DpiAutoName _with({
    required int rung,
    required DateTime? climbedAt,
    required String? strategy,
  }) => DpiAutoName(
    name,
    rung: rung,
    climbedAt: climbedAt,
    strategy: strategy,
    network: network,
    path: path,
    source: source,
  );

  /// [climbedAt], [strategy], [source] and [frozen] are left out: they are this
  /// side's notes, and the same name on the same path and rung is the same
  /// instruction to the router.
  @override
  bool operator ==(Object other) =>
      other is DpiAutoName &&
      other.name == name &&
      other.rung == rung &&
      other.path == path;

  @override
  int get hashCode => Object.hash(name, rung, path);

  @override
  String toString() => line;
}

const String _frozenField = 'frozen';

/// The canonical form of a site name typed by hand, or null when it is not one.
String? dpiSiteName(String text) {
  final name = normalizeRuleValue(RuleKind.zone, text);
  return name != null && name.contains('.') ? name : null;
}
