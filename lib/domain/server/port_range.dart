import 'dart:math';

import 'package:meta/meta.dart';

import 'port_forwarding.dart';

/// Enough that filtering one is not filtering the server, few enough that a
/// small machine's conntrack table does not notice.
const int defaultPortRangeLength = 100;

/// The floor keeps the host's conntrack table from multiplying by seconds.
const Duration minimumHopPeriod = Duration(seconds: 10);
const Duration maximumHopPeriod = Duration(minutes: 10);

enum PortSelection {
  /// A fresh one at every connection, the default.
  random('random'),

  /// The same one every time, so the fallback chain can remember that it worked.
  fixed('fixed');

  const PortSelection(this.wireName);

  final String wireName;

  static PortSelection? fromWireName(String name) {
    for (final selection in values) {
      if (selection.wireName == name) return selection;
    }
    return null;
  }
}

/// How a live session moves inside the band it entered on.
///
/// The cadence is a pair: a hop exactly once a minute is itself a pattern.
@immutable
final class PortHopping {
  const PortHopping({
    this.enabled = false,
    this.minPeriod = defaultMinPeriod,
    this.maxPeriod = defaultMaxPeriod,
    this.settleFor = defaultSettleFor,
  });

  static const Duration defaultMinPeriod = Duration(seconds: 25);
  static const Duration defaultMaxPeriod = Duration(seconds: 70);

  /// How long a hop has to prove itself before its port is called dead.
  static const Duration defaultSettleFor = Duration(seconds: 10);

  final bool enabled;
  final Duration minPeriod;
  final Duration maxPeriod;
  final Duration settleFor;

  bool get isValid =>
      minPeriod >= minimumHopPeriod &&
      maxPeriod <= maximumHopPeriod &&
      maxPeriod >= minPeriod &&
      settleFor > Duration.zero &&
      settleFor <= minPeriod;

  PortHopping copyWith({
    bool? enabled,
    Duration? minPeriod,
    Duration? maxPeriod,
    Duration? settleFor,
  }) => PortHopping(
    enabled: enabled ?? this.enabled,
    minPeriod: minPeriod ?? this.minPeriod,
    maxPeriod: maxPeriod ?? this.maxPeriod,
    settleFor: settleFor ?? this.settleFor,
  );

  @override
  bool operator ==(Object other) =>
      other is PortHopping &&
      other.enabled == enabled &&
      other.minPeriod == minPeriod &&
      other.maxPeriod == maxPeriod &&
      other.settleFor == settleFor;

  @override
  int get hashCode => Object.hash(enabled, minPeriod, maxPeriod, settleFor);
}

/// Two numbers and a dash, null for anything else, including one number.
({Duration minPeriod, Duration maxPeriod})? parseHopPeriods(String text) {
  final ends = text.split('-');
  if (ends.length != 2) return null;

  final from = int.tryParse(ends.first.trim());
  final to = int.tryParse(ends.last.trim());
  if (from == null || to == null) return null;

  final periods = (
    minPeriod: Duration(seconds: from),
    maxPeriod: Duration(seconds: to),
  );
  return PortHopping(
        enabled: true,
        minPeriod: periods.minPeriod,
        maxPeriod: periods.maxPeriod,
      ).isValid
      ? periods
      : null;
}

/// The only shape of hopping that crosses the channel. The current port is not
/// in it: the hopping side reads that out of the engine.
@immutable
final class PortHoppingPlan {
  const PortHoppingPlan({
    required this.ports,
    required this.minPeriod,
    required this.maxPeriod,
    required this.settleFor,
  });

  final PortRange ports;
  final Duration minPeriod;
  final Duration maxPeriod;
  final Duration settleFor;

  @override
  bool operator ==(Object other) =>
      other is PortHoppingPlan &&
      other.ports == ports &&
      other.minPeriod == minPeriod &&
      other.maxPeriod == maxPeriod &&
      other.settleFor == settleFor;

  @override
  int get hashCode => Object.hash(ports, minPeriod, maxPeriod, settleFor);
}

/// One rule on the machine translates the whole band to the container's own
/// port, so configs already handed out keep working.
@immutable
final class ServerPortRange {
  const ServerPortRange({
    required this.ports,
    this.selection = PortSelection.random,
    this.fixedPort,
    this.hopping = const PortHopping(),
  });

  final PortRange ports;
  final PortSelection selection;

  /// Outside the range or absent, the range's start is used, so a stale port is
  /// never an entrance nothing answers on.
  final int? fixedPort;

  final PortHopping hopping;

  int get chosenPort =>
      fixedPort != null && ports.contains(fixedPort!) ? fixedPort! : ports.from;

  /// Null for a session that stays where it entered, as a fixed entrance never
  /// hops and a band of one has nowhere to go.
  PortHoppingPlan? get hopPlan =>
      hopping.enabled &&
          hopping.isValid &&
          selection == PortSelection.random &&
          ports.length > 1
      ? PortHoppingPlan(
          ports: ports,
          minPeriod: hopping.minPeriod,
          maxPeriod: hopping.maxPeriod,
          settleFor: hopping.settleFor,
        )
      : null;

  /// In trying order: two for [PortSelection.random], one for
  /// [PortSelection.fixed], whose stability a random second would undo.
  List<int> entrances([Random? random]) {
    if (selection == PortSelection.fixed) return [chosenPort];

    final generator = random ?? Random();
    final first = ports.from + generator.nextInt(ports.length);
    if (ports.length == 1) return [first];
    // Drawn from the rest of the band, as redrawing is unbounded on a range of two.
    final offset = generator.nextInt(ports.length - 1);
    final second =
        ports.from + (offset >= first - ports.from ? offset + 1 : offset);
    return [first, second];
  }

  ServerPortRange copyWith({
    PortRange? ports,
    PortSelection? selection,
    int? fixedPort,
    PortHopping? hopping,
  }) => ServerPortRange(
    ports: ports ?? this.ports,
    selection: selection ?? this.selection,
    fixedPort: fixedPort ?? this.fixedPort,
    hopping: hopping ?? this.hopping,
  );

  @override
  bool operator ==(Object other) =>
      other is ServerPortRange &&
      other.ports == ports &&
      other.selection == selection &&
      other.chosenPort == chosenPort &&
      other.hopping == hopping;

  @override
  int get hashCode => Object.hash(ports, selection, chosenPort, hopping);
}

/// In the upper half of the port space, at a drawn start: a range every
/// installation puts in the same place fingerprints the client.
ServerPortRange suggestedPortRange([Random? random]) {
  final generator = random ?? Random();
  const int lowest = 32768;
  final from =
      lowest +
      generator.nextInt(maximumPort - lowest - defaultPortRangeLength + 2);
  return ServerPortRange(
    ports: PortRange(from, from + defaultPortRangeLength - 1),
  );
}
