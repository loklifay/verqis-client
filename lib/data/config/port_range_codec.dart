import 'dart:math';

import '../../domain/server/port_forwarding.dart';
import '../../domain/server/port_range.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import 'json_read.dart';

abstract final class PortRangeKeys {
  static const String from = 'from';
  static const String to = 'to';
  static const String selection = 'selection';
  static const String fixedPort = 'fixedPort';

  /// The cadence lives beside the band: hopping needs a band to move within.
  static const String hopping = 'hopping';
  static const String minPeriod = 'minPeriod';
  static const String maxPeriod = 'maxPeriod';
  static const String settleFor = 'settleFor';
}

/// Null unless the patch is applied. An unreadable band is no band, otherwise
/// half a rule would open ports nobody asked for.
ServerPortRange? decodePortRange(Map<String, Object?> settings) {
  final from = readInt(settings, PortRangeKeys.from);
  final to = readInt(settings, PortRangeKeys.to);
  if (from == null || to == null) return null;
  if (from < minimumPort || to > maximumPort || to < from) return null;

  return ServerPortRange(
    ports: PortRange(from, to),
    selection:
        PortSelection.fromWireName(
          readString(settings, PortRangeKeys.selection) ?? '',
        ) ??
        PortSelection.random,
    fixedPort: readInt(settings, PortRangeKeys.fixedPort),
    hopping: _decodeHopping(settings),
  );
}

/// An unreadable cadence turns hopping off rather than falling back on numbers
/// nobody chose.
PortHopping _decodeHopping(Map<String, Object?> settings) {
  const PortHopping off = PortHopping();
  if (settings[PortRangeKeys.hopping] != true) return off;

  final hopping = PortHopping(
    enabled: true,
    minPeriod: _seconds(settings, PortRangeKeys.minPeriod, off.minPeriod),
    maxPeriod: _seconds(settings, PortRangeKeys.maxPeriod, off.maxPeriod),
    settleFor: _seconds(settings, PortRangeKeys.settleFor, off.settleFor),
  );
  return hopping.isValid ? hopping : off;
}

Duration _seconds(
  Map<String, Object?> settings,
  String key,
  Duration fallback,
) {
  final value = readInt(settings, key);
  return value == null ? fallback : Duration(seconds: value);
}

Map<String, Object?> encodePortRange(ServerPortRange range) => {
  PortRangeKeys.from: range.ports.from,
  PortRangeKeys.to: range.ports.to,
  PortRangeKeys.selection: range.selection.wireName,
  if (range.selection == PortSelection.fixed)
    PortRangeKeys.fixedPort: range.chosenPort,
  if (range.hopping.enabled) ...{
    PortRangeKeys.hopping: true,
    PortRangeKeys.minPeriod: range.hopping.minPeriod.inSeconds,
    PortRangeKeys.maxPeriod: range.hopping.maxPeriod.inSeconds,
    PortRangeKeys.settleFor: range.hopping.settleFor.inSeconds,
  },
};

/// What a session is told about its entrance, the cadence in seconds.
Map<String, Object?> encodePortHoppingPlan(PortHoppingPlan plan) => {
  PortRangeKeys.from: plan.ports.from,
  PortRangeKeys.to: plan.ports.to,
  PortRangeKeys.minPeriod: plan.minPeriod.inSeconds,
  PortRangeKeys.maxPeriod: plan.maxPeriod.inSeconds,
  PortRangeKeys.settleFor: plan.settleFor.inSeconds,
};

/// In the order worth trying. Drawn per connection rather than stored, so the
/// random mode draws afresh each time.
List<int> portRangeEntrances(ContainerConfig container, [Random? random]) =>
    decodePortRange(container.settingsOfPatch(ServerPatchId.portRange))
        ?.entrances(random) ??
    const <int>[];

/// Null for a session that is to stay where it entered.
PortHoppingPlan? portHoppingPlan(ContainerConfig container) =>
    decodePortRange(container.settingsOfPatch(ServerPatchId.portRange))
        ?.hopPlan;
