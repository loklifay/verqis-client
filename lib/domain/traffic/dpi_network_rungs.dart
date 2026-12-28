import 'package:meta/meta.dart';

import '../../core/collections.dart';
import '../network/trusted_network.dart';
import 'dpi_auto_name.dart';

/// How long a rung learned on a network is believed there: a network not
/// seen for a month may have changed its box, or be a café never revisited.
const Duration dpiNetworkRungLife = Duration(days: 30);

/// How many networks are remembered. Past it the one learned on longest ago
/// goes: the bound keeps this a cache, not a travel record.
const int dpiNetworkRungLimit = 8;

/// The rungs learned names reached on one network.
@immutable
final class DpiNetworkRung {
  const DpiNetworkRung({
    required this.network,
    required this.names,
    required this.updatedAt,
  });

  final NetworkFingerprint network;
  final List<DpiAutoName> names;

  /// When a rung was last learned here.
  final DateTime updatedAt;

  @override
  bool operator ==(Object other) =>
      other is DpiNetworkRung &&
      other.network == network &&
      listsEqual(other.names, names) &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(network, Object.hashAll(names), updatedAt);
}

/// What the learned list is on each network it was learned on: home may take a
/// name plain that the mobile network only lets through with a fake. The list
/// itself carries one rung per name, the last learned, for a network never seen.
@immutable
final class DpiNetworkRungs {
  const DpiNetworkRungs([this.networks = const []]);

  /// The most recently learned on first.
  final List<DpiNetworkRung> networks;

  /// [moved] as learned on [network] at [now], with that network moved first.
  DpiNetworkRungs record(
    NetworkFingerprint network,
    Iterable<DpiAutoName> moved,
    DateTime now,
  ) {
    final learned = [
      for (final name in moved)
        DpiAutoName(
          name.name,
          rung: name.rung,
          climbedAt: name.climbedAt ?? now,
          strategy: name.strategy,
          path: name.path,
          source: name.source,
        ),
    ];
    if (learned.isEmpty) return this;
    final keys = {for (final name in learned) name.key};
    final previous = networks.where((entry) => entry.network == network);
    final updated = DpiNetworkRung(
      network: network,
      names: [
        for (final entry in previous)
          for (final name in entry.names)
            if (!keys.contains(name.key)) name,
        ...learned,
      ],
      updatedAt: now,
    );
    return DpiNetworkRungs(
      [
        updated,
        for (final entry in networks)
          if (entry.network != network) entry,
      ].take(dpiNetworkRungLimit).toList(growable: false),
    );
  }

  /// Without what is older than [dpiNetworkRungLife] at [now].
  DpiNetworkRungs prunedAt(DateTime now) {
    bool fresh(DateTime? at) =>
        at != null && now.difference(at) < dpiNetworkRungLife;
    final kept = <DpiNetworkRung>[
      for (final entry in networks)
        if (fresh(entry.updatedAt))
          if ([
                for (final name in entry.names)
                  if (fresh(name.climbedAt)) name,
              ]
              case final names when names.isNotEmpty)
            DpiNetworkRung(
              network: entry.network,
              names: names,
              updatedAt: entry.updatedAt,
            ),
    ];
    return listsEqual(kept, networks) ? this : DpiNetworkRungs(kept);
  }

  /// Every name passed through [ready], as a session is to write it.
  DpiNetworkRungs map(DpiAutoName Function(DpiAutoName) ready) =>
      DpiNetworkRungs([
        for (final entry in networks)
          DpiNetworkRung(
            network: entry.network,
            names: [for (final name in entry.names) ready(name)],
            updatedAt: entry.updatedAt,
          ),
      ]);

  /// Without [name] on any network.
  DpiNetworkRungs without(String name) {
    final kept = <DpiNetworkRung>[
      for (final entry in networks)
        if (entry.names.where((learned) => learned.name != name).toList()
            case final names when names.isNotEmpty)
          DpiNetworkRung(
            network: entry.network,
            names: names,
            updatedAt: entry.updatedAt,
          ),
    ];
    return listsEqual(kept, networks) ? this : DpiNetworkRungs(kept);
  }

  /// What [without] takes off for [name].
  DpiNetworkRungs only(String name) => DpiNetworkRungs([
    for (final entry in networks)
      if (entry.names.where((learned) => learned.name == name).toList()
          case final names when names.isNotEmpty)
        DpiNetworkRung(
          network: entry.network,
          names: names,
          updatedAt: entry.updatedAt,
        ),
  ]);

  /// [taken] put back: its names rejoin their network's entry, and a network
  /// no longer held comes back after the rest, within [dpiNetworkRungLimit].
  DpiNetworkRungs joined(DpiNetworkRungs taken) {
    final back = {for (final entry in taken.networks) entry.network: entry};
    final kept = [
      for (final entry in networks)
        if (back.remove(entry.network) case final returning?)
          DpiNetworkRung(
            network: entry.network,
            names: [
              ...entry.names,
              for (final name in returning.names)
                if (!entry.names.any((held) => held.key == name.key)) name,
            ],
            updatedAt: entry.updatedAt,
          )
        else
          entry,
      ...back.values,
    ];
    return DpiNetworkRungs(
      kept.take(dpiNetworkRungLimit).toList(growable: false),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DpiNetworkRungs && listsEqual(other.networks, networks);

  @override
  int get hashCode => Object.hashAll(networks);
}
