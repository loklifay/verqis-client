import 'package:meta/meta.dart';

import '../network/trusted_network.dart';
import 'connection_variant.dart';

/// A strike counts for half as much after each of these.
const Duration strikeHalfLife = Duration(hours: 6);

/// Repeated failures hold a way in back for eighteen hours at most.
const int mostStrikes = 4;

/// A failure that counts, with when the last one came.
@immutable
final class Strike {
  const Strike(this.count, this.at);

  final int count;
  final DateTime at;

  /// Halved once per [strikeHalfLife], rounded down.
  int countAt(DateTime now) {
    final halvings =
        now.difference(at).inMicroseconds ~/ strikeHalfLife.inMicroseconds;
    if (halvings < 0) return count;
    return halvings >= 31 ? 0 : count >> halvings;
  }

  Strike struck(DateTime now) {
    final left = countAt(now);
    return Strike(left >= mostStrikes ? mostStrikes : left + 1, now);
  }

  @override
  bool operator ==(Object other) =>
      other is Strike && other.count == count && other.at == at;

  @override
  int get hashCode => Object.hash(count, at);
}

/// What failed on one network while another way in rose right after.
@immutable
final class StruckOnNetwork {
  const StruckOnNetwork({this.variants = const {}, this.servers = const {}});

  final Map<ConnectionVariant, Strike> variants;

  /// By server id: a subscription's fastest pick passes over these.
  final Map<String, Strike> servers;

  bool get isEmpty => variants.isEmpty && servers.isEmpty;

  /// Without the strikes spent by [now].
  StruckOnNetwork lasting(DateTime now) => StruckOnNetwork(
    variants: {
      for (final MapEntry(:key, :value) in variants.entries)
        if (value.countAt(now) > 0) key: value,
    },
    servers: {
      for (final MapEntry(:key, :value) in servers.entries)
        if (value.countAt(now) > 0) key: value,
    },
  );
}

/// A failure counts against a way in only when another rose on the same
/// network right after it: failing both, the cause is the network or the
/// destination, and nobody is to blame.
@immutable
final class VariantStrikes {
  const VariantStrikes({this.byNetwork = const {}});

  /// Least recently struck first, at most [networksKept].
  final Map<NetworkFingerprint, StruckOnNetwork> byNetwork;

  static const int networksKept = 16;

  Set<ConnectionVariant> variantsOn(
    NetworkFingerprint? network,
    DateTime now,
  ) => {
    if (network != null)
      for (final MapEntry(:key, :value)
          in (byNetwork[network]?.variants ?? const {}).entries)
        if (value.countAt(now) > 0) key,
  };

  Set<String> serversOn(NetworkFingerprint? network, DateTime now) => {
    if (network != null)
      for (final MapEntry(:key, :value)
          in (byNetwork[network]?.servers ?? const {}).entries)
        if (value.countAt(now) > 0) key,
  };

  /// Returns this instance when there is nothing to strike.
  VariantStrikes struck(
    NetworkFingerprint network, {
    Iterable<ConnectionVariant> variants = const [],
    Iterable<String> servers = const [],
    required DateTime now,
  }) {
    if (variants.isEmpty && servers.isEmpty) return this;
    final held = (byNetwork[network] ?? const StruckOnNetwork()).lasting(now);
    final next = StruckOnNetwork(
      variants: {
        ...held.variants,
        for (final variant in variants)
          variant: (held.variants[variant] ?? Strike(0, now)).struck(now),
      },
      servers: {
        ...held.servers,
        for (final server in servers)
          server: (held.servers[server] ?? Strike(0, now)).struck(now),
      },
    );
    final kept = <NetworkFingerprint, StruckOnNetwork>{
      for (final MapEntry(:key, :value) in byNetwork.entries)
        if (key != network) key: value,
    };
    final dropped = kept.length - (networksKept - 1);
    return VariantStrikes(
      byNetwork: {
        for (final entry in kept.entries.skip(dropped > 0 ? dropped : 0))
          entry.key: entry.value,
        network: next,
      },
    );
  }
}
