import 'package:meta/meta.dart';

import '../server/server.dart';

/// The wire and the Wi-Fi of one office share a subnet and are different places.
enum NetworkTransport { wifi, ethernet, cellular, other }

/// Not the SSID, which costs a location permission: the transport, the subnet
/// and the router are free. Both addresses are null on cellular. Collisions are
/// real, so the screen shows what matched.
@immutable
final class NetworkFingerprint {
  const NetworkFingerprint({
    required this.transport,
    this.subnet,
    this.gateway,
  });

  final NetworkTransport transport;

  /// As the platform rendered it, compared verbatim.
  final String? subnet;

  final String? gateway;

  @override
  bool operator ==(Object other) =>
      other is NetworkFingerprint &&
      other.transport == transport &&
      other.subnet == subnet &&
      other.gateway == gateway;

  @override
  int get hashCode => Object.hash(transport, subnet, gateway);

  @override
  String toString() => '${transport.name}/${subnet ?? '-'}/${gateway ?? '-'}';
}

/// Only Android tells [metered], no part of the fingerprint: a network keeps
/// its place in the lists when its cost changes. [routerMac] is the desktop
/// service's alone, null where the router did not name itself.
typedef ObservedNetwork = ({
  NetworkFingerprint fingerprint,
  String? name,
  bool metered,
  String? routerMac,
});

/// Membership is the mark. [fingerprint] stays the key even once names are
/// available, or granting the SSID permission would empty the list.
@immutable
final class TrustedNetwork {
  const TrustedNetwork({
    required this.fingerprint,
    this.label,
    this.name,
    this.routerMac,
  });

  final NetworkFingerprint fingerprint;

  /// Costs no permission and outranks [name].
  final String? label;

  /// As last seen, so a network that is not current still has a name.
  final String? name;

  /// Holds the trust to one router, where namesakes share a fingerprint. Null
  /// trusts whatever router answers.
  final String? routerMac;

  /// What tells one entry from another: namesakes bound to their routers stand
  /// side by side.
  (NetworkFingerprint, String?) get place => (fingerprint, routerMac);

  /// [routersRead] is whether this platform asks routers who they are. There an
  /// unnamed one is not the router of a bound entry, as the service decides.
  bool covers(ObservedNetwork network, {required bool routersRead}) {
    if (fingerprint != network.fingerprint) return false;
    return switch ((routerMac, network.routerMac)) {
      (null, _) => true,
      (_, null) => !routersRead,
      (final bound?, final seen?) => bound.toLowerCase() == seen.toLowerCase(),
    };
  }

  String? get title => label ?? name;

  TrustedNetwork copyWith({String? label, String? name, String? routerMac}) =>
      TrustedNetwork(
        fingerprint: fingerprint,
        label: label ?? this.label,
        name: name ?? this.name,
        routerMac: routerMac ?? this.routerMac,
      );

  @override
  bool operator ==(Object other) =>
      other is TrustedNetwork &&
      other.fingerprint == fingerprint &&
      other.label == label &&
      other.name == name &&
      other.routerMac == routerMac;

  @override
  int get hashCode => Object.hash(fingerprint, label, name, routerMac);
}

/// The server raised wherever the device stands on [transport], or only on
/// the one network [fingerprint] names. The second outranks the first.
@immutable
final class NetworkServerRule {
  const NetworkServerRule({
    required this.transport,
    this.fingerprint,
    required this.serverId,
    this.container,
  });

  final NetworkTransport transport;
  final NetworkFingerprint? fingerprint;
  final String serverId;

  /// The container to enter the server by, null for the one it has chosen.
  final String? container;

  /// [container] as [server] carries it now. One removed since leaves the
  /// server's own choice.
  ContainerConfig? containerOn(Server server) {
    final named = container;
    if (named == null) return null;
    final carried = server.tunnelContainerNamed(named);
    return carried != null && carried.isConnectable ? carried : null;
  }

  /// Whether this rule names the same place as [other], whatever server.
  bool samePlace(NetworkServerRule other) =>
      other.transport == transport && other.fingerprint == fingerprint;

  @override
  bool operator ==(Object other) =>
      other is NetworkServerRule &&
      other.transport == transport &&
      other.fingerprint == fingerprint &&
      other.serverId == serverId &&
      other.container == container;

  @override
  int get hashCode => Object.hash(transport, fingerprint, serverId, container);
}
