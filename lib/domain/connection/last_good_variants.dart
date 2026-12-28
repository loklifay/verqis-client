import 'package:meta/meta.dart';

import '../network/trusted_network.dart';
import 'connection_variant.dart';

/// Home Wi-Fi and a train's mobile network block different things, so what
/// worked is kept per network, beside the last one overall.
@immutable
final class LastGoodVariants {
  const LastGoodVariants({this.anywhere, this.byNetwork = const {}});

  final ConnectionVariant? anywhere;

  /// Least recently remembered first, at most [networksKept].
  final Map<NetworkFingerprint, ConnectionVariant> byNetwork;

  static const int networksKept = 16;

  /// A network nothing worked on yet gets the last one overall, still the
  /// best guess there.
  ConnectionVariant? on(NetworkFingerprint? network) =>
      (network == null ? null : byNetwork[network]) ?? anywhere;

  /// Returns this instance when nothing would change, so nothing is written.
  LastGoodVariants remembered(
    ConnectionVariant variant, {
    NetworkFingerprint? network,
  }) {
    final networkHeld =
        network == null ||
        (byNetwork[network] == variant && byNetwork.keys.last == network);
    if (anywhere == variant && networkHeld) return this;
    if (network == null) {
      return LastGoodVariants(anywhere: variant, byNetwork: byNetwork);
    }
    final kept = <NetworkFingerprint, ConnectionVariant>{
      for (final entry in byNetwork.entries)
        if (entry.key != network) entry.key: entry.value,
    };
    final dropped = kept.length - (networksKept - 1);
    return LastGoodVariants(
      anywhere: variant,
      byNetwork: <NetworkFingerprint, ConnectionVariant>{
        for (final entry in kept.entries.skip(dropped > 0 ? dropped : 0))
          entry.key: entry.value,
        network: variant,
      },
    );
  }
}
