import 'package:meta/meta.dart';

import '../../core/collections.dart';

/// Lives on the entry container: the same machine is an ordinary server for
/// every other device. The WireGuard family keeps this in its patch settings.
@immutable
final class MultihopExit {
  const MultihopExit({required this.serverId, required this.container});

  final String serverId;
  final String container;

  @override
  bool operator ==(Object other) =>
      other is MultihopExit &&
      other.serverId == serverId &&
      other.container == container;

  @override
  int get hashCode => Object.hash(serverId, container);

  @override
  String toString() => 'MultihopExit($serverId, $container)';
}

/// How many servers a chain of the client holds, the exit among them. Every
/// WireGuard-family one takes 60 bytes or more of each packet.
const int longestClientChain = 4;

/// Lives on the exit container: a server of a chain the client builds, the
/// exit's session raised inside it. Neither server is changed, so it suits a config that came
/// from a subscription or a file as well as one of our own.
@immutable
final class ClientEntry {
  const ClientEntry({
    required this.serverId,
    required this.container,
    this.stay = ChainStay.none,
  });

  final String serverId;
  final String container;

  /// What leaves from this server rather than going on to the next.
  final ChainStay stay;

  ClientEntry keeping(ChainStay stay) =>
      ClientEntry(serverId: serverId, container: container, stay: stay);

  @override
  bool operator ==(Object other) =>
      other is ClientEntry &&
      other.serverId == serverId &&
      other.container == container &&
      other.stay == stay;

  @override
  int get hashCode => Object.hash(serverId, container, stay);
}

/// What leaves from a server of a chain itself rather than going on to the
/// next: countries and subnets, by address. IPv4 only.
@immutable
final class ChainStay {
  const ChainStay({
    this.countries = const [],
    this.subnets = const [],
    this.packedRanges = '',
  });

  static const ChainStay none = ChainStay();

  /// Codes of the country table, in lower case.
  final List<String> countries;

  final List<String> subnets;

  /// The addresses of both as of the last save, so the patch can be laid again
  /// with no table at hand.
  final String packedRanges;

  bool get isEmpty => countries.isEmpty && subnets.isEmpty;

  bool choosesAs(ChainStay other) =>
      listsEqual(countries, other.countries) &&
      listsEqual(subnets, other.subnets);

  @override
  bool operator ==(Object other) =>
      other is ChainStay &&
      choosesAs(other) &&
      other.packedRanges == packedRanges;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(countries),
    Object.hashAll(subnets),
    packedRanges,
  );
}

/// The settings of the entry's patch, hence the link's private key: the link is
/// an access of the exit issued here, kept like `client_priv_key`.
@immutable
final class MultihopLink {
  const MultihopLink({
    required this.exitServerId,
    required this.exitContainer,
    required this.exitClientId,
    required this.address,
    required this.config,
    this.signatures = const {},
    this.packetCost = 0,
    this.addresses = const [],
    this.stay = ChainStay.none,
  });

  final String exitServerId;
  final String exitContainer;

  /// The public key made here, also the id of the exit's access row.
  final String exitClientId;

  /// Never on an interface: the entry rewrites sources to it, since an address on
  /// `hop0` would shadow one of the entry's own clients.
  final String address;

  /// No `Address`, no `DNS`, `Table = off`, and the exit's obfuscation.
  final String config;

  /// Set on the running interface: `awg-quick` stops at a value in angle brackets.
  final Map<String, String> signatures;

  /// The hook subtracts it from the entry's own link size, which is not known
  /// where the chain is built.
  final int packetCost;

  /// Everything else on the entry leaves as before.
  final List<String> addresses;

  final ChainStay stay;

  MultihopLink going(List<String> addresses, {required ChainStay stay}) =>
      MultihopLink(
        exitServerId: exitServerId,
        exitContainer: exitContainer,
        exitClientId: exitClientId,
        address: address,
        config: config,
        signatures: signatures,
        packetCost: packetCost,
        addresses: addresses,
        stay: stay,
      );

  /// The file, the signature packets and the packet cost move together, or the
  /// link comes up and handshakes with nobody.
  MultihopLink onSet({
    required String config,
    required Map<String, String> signatures,
    required int packetCost,
  }) => MultihopLink(
    exitServerId: exitServerId,
    exitContainer: exitContainer,
    exitClientId: exitClientId,
    address: address,
    config: config,
    signatures: signatures,
    packetCost: packetCost,
    addresses: addresses,
    stay: stay,
  );

  MultihopExit get exit =>
      MultihopExit(serverId: exitServerId, container: exitContainer);
}

/// The exit is only a peer of `hop0`, so the handshake age is all the entry
/// can see. Null means never handshaked, which is a dead exit.
@immutable
final class MultihopLinkHealth {
  const MultihopLinkHealth({
    required this.interfaceUp,
    this.handshakeAge,
    this.received = 0,
    this.sent = 0,
  });

  static const MultihopLinkHealth down = MultihopLinkHealth(interfaceUp: false);

  final bool interfaceUp;
  final Duration? handshakeAge;
  final int received;
  final int sent;

  @override
  bool operator ==(Object other) =>
      other is MultihopLinkHealth &&
      other.interfaceUp == interfaceUp &&
      other.handshakeAge == handshakeAge &&
      other.received == received &&
      other.sent == sent;

  @override
  int get hashCode => Object.hash(interfaceUp, handshakeAge, received, sent);
}
