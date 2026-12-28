import '../../domain/network/trusted_network.dart';
import '../config/json_read.dart';

/// The tunnel config carries [encodeFingerprint] verbatim, so the service
/// parses one spelling.
abstract final class NetworkKeys {
  static const String trustedNetworks = 'Conf/trustedNetworks';

  static const String networks = 'networks';
  static const String transport = 'transport';
  static const String subnet = 'subnet';
  static const String gateway = 'gateway';
  static const String label = 'label';
  static const String name = 'name';
  static const String gatewayMac = 'gatewayMac';
  static const String metered = 'metered';
  static const String servers = 'servers';
  static const String serverId = 'serverId';
  static const String container = 'container';
  static const String containers = 'containers';
  static const String network = 'network';
}

Map<String, Object?> encodeFingerprint(NetworkFingerprint fingerprint) =>
    <String, Object?>{
      NetworkKeys.transport: fingerprint.transport.name,
      if (fingerprint.subnet != null) NetworkKeys.subnet: fingerprint.subnet,
      if (fingerprint.gateway != null) NetworkKeys.gateway: fingerprint.gateway,
    };

/// Null for an unknown transport, so a newer document loses an entry, not the
/// list.
NetworkFingerprint? decodeFingerprint(Map<String, Object?> entry) {
  final transport = readString(entry, NetworkKeys.transport);
  for (final candidate in NetworkTransport.values) {
    if (candidate.name == transport) {
      return NetworkFingerprint(
        transport: candidate,
        subnet: readString(entry, NetworkKeys.subnet),
        gateway: readString(entry, NetworkKeys.gateway),
      );
    }
  }
  return null;
}

/// Null when nothing answered or the transport is unknown. Keys arrive as
/// [Object] from a channel and [String] from the service.
ObservedNetwork? decodeObservedNetwork(Object? value) {
  if (value is! Map) return null;
  final entry = <String, Object?>{
    for (final field in value.entries)
      if (field.key case final String key) key: field.value,
  };
  final fingerprint = decodeFingerprint(entry);
  if (fingerprint == null) return null;
  return (
    fingerprint: fingerprint,
    name: readString(entry, NetworkKeys.name),
    metered: readBool(entry, NetworkKeys.metered) ?? false,
    routerMac: readString(entry, NetworkKeys.gatewayMac),
  );
}

Map<String, Object?> encodeTrustedNetworks(List<TrustedNetwork> networks) =>
    <String, Object?>{
      NetworkKeys.networks: [
        for (final network in networks)
          <String, Object?>{
            ...encodeFingerprint(network.fingerprint),
            if (network.label != null) NetworkKeys.label: network.label,
            if (network.name != null) NetworkKeys.name: network.name,
            if (network.routerMac != null)
              NetworkKeys.gatewayMac: network.routerMac,
          },
      ],
    };

List<TrustedNetwork> decodeTrustedNetworks(Map<String, Object?> document) => [
  for (final entry in readObjectList(document, NetworkKeys.networks))
    if (decodeFingerprint(entry) case final NetworkFingerprint fingerprint)
      TrustedNetwork(
        fingerprint: fingerprint,
        label: readString(entry, NetworkKeys.label),
        name: readString(entry, NetworkKeys.name),
        routerMac: readString(entry, NetworkKeys.gatewayMac),
      ),
];

/// A rule naming one network carries its fingerprint under
/// [NetworkKeys.network], one for every network of a kind the transport alone.
List<Map<String, Object?>> encodeNetworkServers(
  List<NetworkServerRule> rules,
) => [
  for (final rule in rules)
    <String, Object?>{
      NetworkKeys.transport: rule.transport.name,
      if (rule.fingerprint case final fingerprint?)
        NetworkKeys.network: encodeFingerprint(fingerprint),
      NetworkKeys.serverId: rule.serverId,
      NetworkKeys.container: ?rule.container,
    },
];

List<NetworkServerRule> decodeNetworkServers(Map<String, Object?> document) => [
  for (final entry in readObjectList(document, NetworkKeys.servers))
    if ((decodeFingerprint(entry), readString(entry, NetworkKeys.serverId))
        case (final NetworkFingerprint kind, final String serverId))
      NetworkServerRule(
        transport: kind.transport,
        fingerprint: switch (readObject(entry, NetworkKeys.network)) {
          final network when network.isNotEmpty => decodeFingerprint(network),
          _ => null,
        },
        serverId: serverId,
        container: readString(entry, NetworkKeys.container),
      ),
];

/// The containers of one server that did not answer on [network]: a rule naming
/// one of them does not force it again before the network changes.
Map<String, Object?> encodePassedWays(
  NetworkFingerprint network,
  Set<String> containers,
) => <String, Object?>{
  NetworkKeys.network: encodeFingerprint(network),
  NetworkKeys.containers: containers.toList(),
};
