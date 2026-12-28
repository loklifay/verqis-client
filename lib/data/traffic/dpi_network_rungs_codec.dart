import 'dart:convert';

import '../../domain/traffic/dpi_auto_name.dart';
import '../../domain/traffic/dpi_network_rungs.dart';
import '../config/json_read.dart';
import '../network/trusted_networks_codec.dart';
import 'dpi_strategy_codec.dart';

const String _at = 'at';
const String _names = 'names';

/// One JSON object a network, in the order of [DpiNetworkRungs.networks]: the
/// fingerprint as the service parses it, and the names as stored lines.
List<String> encodeDpiNetworkRungs(DpiNetworkRungs rungs) => [
  for (final entry in rungs.networks)
    jsonEncode(<String, Object?>{
      ...encodeFingerprint(entry.network),
      _at: entry.updatedAt.millisecondsSinceEpoch,
      _names: [for (final name in entry.names) name.line],
    }),
];

/// An entry that does not read is dropped, not the table.
DpiNetworkRungs decodeDpiNetworkRungs(List<String> stored) {
  final networks = <DpiNetworkRung>[];
  for (final text in stored) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      continue;
    }
    if (decoded is! Map<String, Object?>) continue;
    final network = decodeFingerprint(decoded);
    final at = readInt(decoded, _at);
    if (network == null || at == null) continue;
    networks.add(
      DpiNetworkRung(
        network: network,
        names: [
          for (final line in readStringList(decoded, _names))
            ...DpiAutoName.parse(line).onEveryStream(),
        ],
        updatedAt: DateTime.fromMillisecondsSinceEpoch(at),
      ),
    );
  }
  return DpiNetworkRungs(networks);
}

/// What the service picks from by the network under the session: per
/// network, the router's `auto.names`.
List<Map<String, Object?>> sessionDpiNetworkRungs(DpiNetworkRungs rungs) => [
  for (final entry in rungs.networks)
    <String, Object?>{
      ...encodeFingerprint(entry.network),
      _names: [for (final learned in entry.names) dpiAutoNameEntry(learned)],
    },
];

/// One learned name as the router's `auto.names` reads it.
Map<String, Object?> dpiAutoNameEntry(DpiAutoName learned) => {
  DpiKeys.autoName: learned.name,
  if (learned.rung != 0) DpiKeys.autoRung: learned.rung,
  DpiKeys.autoPath: ?learned.path,
  DpiKeys.autoStrategy: ?learned.strategy,
  DpiKeys.autoSource: ?learned.source,
  if (learned.frozen) DpiKeys.autoFrozen: true,
};
