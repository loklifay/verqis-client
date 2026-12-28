import 'dart:convert';

import '../../domain/connection/connection_variant.dart';
import '../../domain/network/trusted_network.dart';
import '../config/json_read.dart';
import 'trusted_networks_codec.dart';

const String _variant = 'variant';

/// One JSON object per network, in [LastGoodVariants.byNetwork] order.
List<String> encodeLastGoodByNetwork(
  Map<NetworkFingerprint, ConnectionVariant> byNetwork,
) => <String>[
  for (final entry in byNetwork.entries)
    jsonEncode(<String, Object?>{
      ...encodeFingerprint(entry.key),
      _variant: entry.value.encode(),
    }),
];

/// An entry that does not read is dropped, not the whole list.
Map<NetworkFingerprint, ConnectionVariant> decodeLastGoodByNetwork(
  List<String>? stored,
) => <NetworkFingerprint, ConnectionVariant>{
  for (final line in stored ?? const <String>[])
    if (_entryOf(line) case (final network, final variant)) network: variant,
};

(NetworkFingerprint, ConnectionVariant)? _entryOf(String line) {
  final decoded = decodeJsonObject(line);
  if (decoded == null) return null;
  final network = decodeFingerprint(decoded);
  final variant = ConnectionVariant.decode(readString(decoded, _variant));
  if (network == null || variant == null) return null;
  return (network, variant);
}
