import 'dart:convert';

import '../../domain/connection/connection_variant.dart';
import '../../domain/connection/variant_strikes.dart';
import '../../domain/network/trusted_network.dart';
import '../config/json_read.dart';
import 'trusted_networks_codec.dart';

const String _variants = 'variants';
const String _servers = 'servers';
const String _count = 'count';
const String _at = 'at';

/// One JSON object per network, in [VariantStrikes.byNetwork] order.
List<String> encodeVariantStrikes(VariantStrikes strikes) => <String>[
  for (final MapEntry(key: network, value: struck) in strikes.byNetwork.entries)
    jsonEncode(<String, Object?>{
      ...encodeFingerprint(network),
      _variants: <String, Object?>{
        for (final MapEntry(:key, :value) in struck.variants.entries)
          key.encode(): _encodeStrike(value),
      },
      _servers: <String, Object?>{
        for (final MapEntry(:key, :value) in struck.servers.entries)
          key: _encodeStrike(value),
      },
    }),
];

/// An entry that does not read is dropped, not the whole list.
VariantStrikes decodeVariantStrikes(List<String>? stored) => VariantStrikes(
  byNetwork: <NetworkFingerprint, StruckOnNetwork>{
    for (final line in stored ?? const <String>[])
      if (_entryOf(line) case (final network, final struck)) network: struck,
  },
);

Map<String, Object?> _encodeStrike(Strike strike) => <String, Object?>{
  _count: strike.count,
  _at: strike.at.millisecondsSinceEpoch,
};

Strike? _decodeStrike(Object? stored) {
  if (stored is! Map<String, Object?>) return null;
  final count = readInt(stored, _count);
  final at = readInt(stored, _at);
  if (count == null || at == null || count <= 0) return null;
  return Strike(
    count > mostStrikes ? mostStrikes : count,
    DateTime.fromMillisecondsSinceEpoch(at),
  );
}

(NetworkFingerprint, StruckOnNetwork)? _entryOf(String line) {
  final decoded = decodeJsonObject(line);
  if (decoded == null) return null;
  final network = decodeFingerprint(decoded);
  if (network == null) return null;
  final struck = StruckOnNetwork(
    variants: <ConnectionVariant, Strike>{
      for (final MapEntry(:key, :value) in readObject(
        decoded,
        _variants,
      ).entries)
        if ((ConnectionVariant.decode(key), _decodeStrike(value)) case (
          final variant?,
          final strike?,
        ))
          variant: strike,
    },
    servers: <String, Strike>{
      for (final MapEntry(:key, :value) in readObject(
        decoded,
        _servers,
      ).entries)
        key: ?_decodeStrike(value),
    },
  );
  return struck.isEmpty ? null : (network, struck);
}
