import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/collections.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import 'config_keys.dart';
import 'json_read.dart';
import 'protocol_codec.dart';
import 'wireguard_conf.dart';
import 'xray_flavour.dart';

/// A way in whose port this device dials: a container, and for XRay one of its
/// entrances.
@immutable
final class EndpointWay {
  const EndpointWay({
    required this.containerName,
    required this.port,
    this.entrance,
  });

  final String containerName;

  /// Null outside XRay.
  final XrayEntrance? entrance;

  final int port;

  EndpointWay withPort(int port) =>
      EndpointWay(containerName: containerName, port: port, entrance: entrance);

  @override
  bool operator ==(Object other) =>
      other is EndpointWay &&
      other.containerName == containerName &&
      other.entrance == entrance &&
      other.port == port;

  @override
  int get hashCode => Object.hash(containerName, entrance, port);
}

/// What this device dials: one address for the server, a port per way in.
@immutable
final class ConnectionEndpoint {
  const ConnectionEndpoint({required this.host, required this.ways});

  final String host;
  final List<EndpointWay> ways;

  int? portOf(String containerName, XrayEntrance? entrance) => ways
      .where(
        (way) => way.containerName == containerName && way.entrance == entrance,
      )
      .firstOrNull
      ?.port;

  @override
  bool operator ==(Object other) =>
      other is ConnectionEndpoint &&
      other.host == host &&
      listsEqual(other.ways, ways);

  @override
  int get hashCode => Object.hash(host, Object.hashAll(ways));
}

/// Null for a server this device dials by no address. The address is the
/// default container's, as the stage shows it.
ConnectionEndpoint? connectionEndpointOf(Server server) {
  final tunnels = server.tunnelContainers;
  final host = [
    ?server.defaultContainer,
    ...tunnels,
  ].map((container) => _hostOf(container.protocolConfig)).nonNulls.firstOrNull;
  if (host == null) return null;
  return ConnectionEndpoint(
    host: host,
    ways: [for (final container in tunnels) ..._waysOf(container)],
  );
}

/// [server] dialling [endpoint]. Each container gives up the address it had
/// itself, so a chain or balancer inside a document keeps its other servers.
Server withEndpoint(
  Server server,
  ConnectionEndpoint endpoint, {
  bool machineMoved = false,
}) => server.withConnectionEndpoint(
  hostName: endpoint.host,
  machineMoved: machineMoved,
  containers: [
    for (final container in server.containers) _moved(container, endpoint),
  ],
);

/// [container] moved to [port] on its machine: the server half, which the
/// patches aim at, and this device's own key, at the address it already has.
ContainerConfig withEntrancePort(ContainerConfig container, int port) {
  final host = _hostOf(container.protocolConfig);
  final moved = host == null
      ? container
      : _moved(
          container,
          ConnectionEndpoint(
            host: host,
            ways: [
              EndpointWay(
                containerName: container.containerName,
                port: port,
                entrance: container.protocolConfig is XrayProtocolConfig
                    ? XrayEntrance.main
                    : null,
              ),
            ],
          ),
        );
  final config = moved.protocolConfig;
  return moved.copyWith(
    protocolConfig: decodeProtocolConfig(config.protocolName, {
      ...encodeProtocolConfig(config),
      ConfigKeys.port: '$port',
    }),
  );
}

/// An access handed out at [from], dialling [to] now. Its port is the
/// container's own and stays, as does one handed out under another name.
ContainerConfig withIssuedHost(
  ContainerConfig container, {
  required String from,
  required String to,
}) {
  final host = _hostOf(container.protocolConfig);
  if (host == null || host.toLowerCase() != from.toLowerCase()) {
    return container;
  }
  return _moved(container, ConnectionEndpoint(host: to, ways: const []));
}

String? _hostOf(ProtocolConfig config) => switch (config) {
  AwgProtocolConfig(:final clientConfig?) ||
  WireGuardProtocolConfig(:final clientConfig?) => clientConfig.hostName,
  XrayProtocolConfig(:final clientConfig?) => xrayEndpointOf(
    clientConfig.nativeConfig,
  )?.host,
  Ikev2ProtocolConfig(:final clientConfig?) => clientConfig.hostName,
  _ => null,
};

/// An XRay entrance that dials another server, or storage, has no port here.
List<EndpointWay> _waysOf(ContainerConfig container) {
  final name = container.containerName;
  switch (container.protocolConfig) {
    case AwgProtocolConfig(:final clientConfig?) ||
        WireGuardProtocolConfig(:final clientConfig?):
      return [EndpointWay(containerName: name, port: clientConfig.port)];
    case XrayProtocolConfig(:final clientConfig?):
      final host = xrayEndpointOf(clientConfig.nativeConfig)?.host;
      return [
        for (final entrance in XrayEntrance.values)
          if (clientConfig.documentOf(entrance) case final document?)
            if (xrayEndpointOf(document)
                case (host: final dialled, port: final port?)
                when dialled.toLowerCase() == host?.toLowerCase())
              EndpointWay(containerName: name, port: port, entrance: entrance),
      ];
    default:
      return const [];
  }
}

ContainerConfig _moved(ContainerConfig container, ConnectionEndpoint endpoint) {
  final config = container.protocolConfig;
  final from = _hostOf(config);
  if (from == null) return container;
  final host = endpoint.host;
  int? portOf(XrayEntrance? entrance) =>
      endpoint.portOf(container.containerName, entrance);

  final client = switch (config) {
    AwgProtocolConfig() || WireGuardProtocolConfig() => _wireGuardClient(
      config.client,
      host,
      portOf(null),
    ),
    XrayProtocolConfig() => _xrayClient(config.client, from, host, portOf),
    Ikev2ProtocolConfig() => _ikev2Client(config.client, from, host),
    _ => config.client,
  };
  final port = portOf(null);
  final mirrorsPort =
      port != null &&
      readBool(config.server, ConfigKeys.isThirdPartyConfig) == true &&
      (config is AwgProtocolConfig || config is WireGuardProtocolConfig);
  return container.copyWith(
    protocolConfig: decodeProtocolConfig(config.protocolName, {
      ...config.server,
      // The server half of an issued key keeps the container's own port, which machine patches aim at.
      if (mirrorsPort) ConfigKeys.port: '$port',
      ConfigKeys.lastConfig: jsonEncode(client),
    }),
  );
}

Map<String, Object?> _wireGuardClient(
  Map<String, Object?> client,
  String host,
  int? port,
) {
  final dialled = port ?? readInt(client, ConfigKeys.port);
  final conf = readString(client, ConfigKeys.config);
  return {
    ...client,
    ConfigKeys.hostName: host,
    ConfigKeys.port: ?dialled,
    if (conf != null && dialled != null)
      ConfigKeys.config: withConfEndpoint(conf, host, dialled),
  };
}

/// Two dialects: a key issued here wraps each entrance's document, an imported
/// one is the document itself.
Map<String, Object?> _xrayClient(
  Map<String, Object?> client,
  String from,
  String host,
  int? Function(XrayEntrance? entrance) portOf,
) {
  final wrapped = readString(client, ConfigKeys.config);
  if (wrapped == null) {
    return withXrayDocumentEndpoint(
      client,
      from: from,
      host: host,
      port: portOf(XrayEntrance.main),
    );
  }

  String moved(String document, XrayEntrance entrance) => withXrayEndpoint(
    document,
    from: from,
    host: host,
    port: portOf(entrance),
  );
  return {
    ...client,
    ConfigKeys.config: moved(wrapped, XrayEntrance.main),
    for (final entrance in XrayEntrance.values)
      if (xrayEntranceKey(entrance) case final key?)
        if (readString(client, key) case final document?)
          key: moved(document, entrance),
  };
}

/// A name given up for an address stays the identity the server proves, which
/// the address alone would no longer name.
Map<String, Object?> _ikev2Client(
  Map<String, Object?> client,
  String from,
  String host,
) {
  final pinsName =
      InternetAddress.tryParse(from) == null &&
      InternetAddress.tryParse(host) != null &&
      readString(client, Ikev2Keys.remoteId) == null;
  return {
    ...client,
    ConfigKeys.hostName: host,
    if (pinsName) Ikev2Keys.remoteId: from,
  };
}
