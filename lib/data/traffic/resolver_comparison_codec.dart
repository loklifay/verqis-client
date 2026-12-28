import '../../domain/traffic/resolver_comparison.dart';
import '../config/json_read.dart';

/// The shape every engine answers in: `{"tunnel": {...}, "network": {...}}`,
/// each side `{"resolver", "status", "rcode", "addresses", "rcodeA",
/// "rcodeAAAA", "truncated"}`. Null for anything unreadable, never half an answer.
ResolverComparison? parseResolverComparison(String? encoded) {
  if (encoded == null || encoded.isEmpty) return null;
  final decoded = decodeJsonObject(encoded);
  if (decoded == null) return null;
  return resolverComparisonOf(decoded);
}

/// For the desktop service, whose answer arrives already decoded.
ResolverComparison? resolverComparisonOf(Map<String, Object?> decoded) {
  final tunnel = _side(readObject(decoded, 'tunnel'));
  final network = _side(readObject(decoded, 'network'));
  if (tunnel == null || network == null) return null;
  return ResolverComparison(tunnel: tunnel, network: network);
}

ResolverSide? _side(Map<String, Object?> side) {
  final status = ResolverStatus.values.asNameMap()[readString(side, 'status')];
  if (status == null) return null;
  return ResolverSide(
    status: status,
    resolver: readString(side, 'resolver'),
    rcode: readInt(side, 'rcode') ?? rcodeSuccess,
    addresses: readStringList(side, 'addresses'),
    rcodeA: readInt(side, 'rcodeA'),
    rcodeAaaa: readInt(side, 'rcodeAAAA'),
    truncated: readBool(side, 'truncated') ?? false,
  );
}
