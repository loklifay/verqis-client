import 'package:meta/meta.dart';

import '../../core/ip/subnet.dart';

enum ResolverStatus {
  answered,
  silent,

  /// The question could not be sent at all.
  failed,

  /// Nobody to ask: the network named no resolver.
  none,
}

/// DNS response codes the screen tells apart (RFC 1035 §4.1.1).
const int rcodeSuccess = 0;
const int rcodeServerFailure = 2;
const int rcodeNameError = 3;

enum AddressFamily { ipv4, ipv6 }

@immutable
final class ResolverSide {
  const ResolverSide({
    required this.status,
    this.resolver,
    this.rcode = rcodeSuccess,
    this.addresses = const [],
    this.rcodeA,
    this.rcodeAaaa,
    this.truncated = false,
  });

  final ResolverStatus status;
  final String? resolver;
  final int rcode;
  final List<String> addresses;

  /// Each address question's own code, null for one that never came back.
  final int? rcodeA;
  final int? rcodeAaaa;

  /// An answer was cut short and could not be read whole, so addresses may be
  /// missing.
  final bool truncated;

  bool get resolved =>
      status == ResolverStatus.answered &&
      rcode == rcodeSuccess &&
      addresses.isNotEmpty;

  /// The family refused or never answered while the other succeeded. A null
  /// [rcode] is silence.
  ({AddressFamily family, int? rcode})? get incomplete {
    if (status != ResolverStatus.answered) return null;
    return switch ((rcodeA, rcodeAaaa)) {
      (rcodeSuccess, final rcode) when rcode != rcodeSuccess => (
        family: AddressFamily.ipv6,
        rcode: rcode,
      ),
      (final rcode, rcodeSuccess) when rcode != rcodeSuccess => (
        family: AddressFamily.ipv4,
        rcode: rcode,
      ),
      _ => null,
    };
  }
}

/// Read in this order, the first that holds.
enum ResolverVerdict {
  /// Nothing to compare against: the session's resolver did not answer.
  tunnelSilent,
  networkUnasked,

  /// A side got no address, and its answer was cut short.
  truncated,

  /// The network's resolver kept quiet about a name the tunnel answered for.
  networkSilent,

  /// The network gave an address for a name the tunnel has none for.
  tunnelEmpty,

  /// It failed on a name the tunnel resolved, which a resolver does for reasons
  /// of its own.
  networkFails,

  /// No such name, a refusal or an empty answer from the network for a name
  /// the tunnel resolved: how a blocklist resolver answers.
  networkBlocks,

  /// An address no site stands at, where the tunnel gave a public one: a stub
  /// page or a sinkhole.
  networkSpoofs,
  same,

  /// Both public and apart: a CDN answers each network with its nearest node.
  differentPublic,
}

@immutable
final class ResolverComparison {
  const ResolverComparison({required this.tunnel, required this.network});

  final ResolverSide tunnel;
  final ResolverSide network;

  ResolverVerdict get verdict {
    if (tunnel.status != ResolverStatus.answered) {
      return ResolverVerdict.tunnelSilent;
    }
    switch (network.status) {
      case ResolverStatus.none || ResolverStatus.failed:
        return ResolverVerdict.networkUnasked;
      case ResolverStatus.silent:
        return ResolverVerdict.networkSilent;
      case ResolverStatus.answered:
        break;
    }
    if (tunnel.truncated && !tunnel.resolved ||
        network.truncated && !network.resolved) {
      return ResolverVerdict.truncated;
    }
    if (!tunnel.resolved) {
      return network.resolved
          ? ResolverVerdict.tunnelEmpty
          : ResolverVerdict.same;
    }
    if (!network.resolved) {
      final rcode = network.incomplete?.rcode ?? network.rcode;
      return rcode == rcodeServerFailure
          ? ResolverVerdict.networkFails
          : ResolverVerdict.networkBlocks;
    }
    if (network.addresses.any(_unroutable) &&
        !tunnel.addresses.any(_unroutable)) {
      return ResolverVerdict.networkSpoofs;
    }
    final theirs = network.addresses.toSet();
    return tunnel.addresses.any(theirs.contains)
        ? ResolverVerdict.same
        : ResolverVerdict.differentPublic;
  }
}

/// No public site answers at these (RFC 6890 and its successors). A resolver
/// that names one for a real site is pointing somewhere else on purpose.
const List<String> _unroutablePrefixes = <String>[
  '0.0.0.0/8',
  '10.0.0.0/8',
  '100.64.0.0/10',
  '127.0.0.0/8',
  '169.254.0.0/16',
  '172.16.0.0/12',
  '192.0.0.0/24',
  '192.0.2.0/24',
  '192.168.0.0/16',
  '198.18.0.0/15',
  '198.51.100.0/24',
  '203.0.113.0/24',
  '224.0.0.0/3',
  '::/127',
  '100::/64',
  '2001:db8::/32',
  'fc00::/7',
  'fe80::/10',
  'ff00::/8',
];

bool _unroutable(String address) =>
    _unroutablePrefixes.any((prefix) => cidrContains(prefix, address));
