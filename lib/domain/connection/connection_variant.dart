import 'package:meta/meta.dart';

import '../protocol/protocol_config.dart';
import '../protocol/vpn_protocol.dart';
import '../server/fallback_scope.dart';
import '../server/server.dart';
import '../server/server_catalog.dart';

/// The unit the fallback chain steps through. No protocol: the container
/// decides it.
@immutable
final class ConnectionVariant {
  const ConnectionVariant({
    required this.serverId,
    required this.containerName,
    this.endpoint,
    this.cutHandshake = false,
    this.entrance = XrayEntrance.main,
    this.secondSet = false,
    this.viaSpareEntry = false,
  });

  final String serverId;
  final String containerName;

  /// The port as text, null is whatever the container's config carries. The host
  /// is left out, being the same for every way in.
  final String? endpoint;

  /// The same server and key with the handshake split, against a box reading the
  /// name it is shown.
  final bool cutHandshake;

  /// Which entrance of an XRay container. One beside the main one is never cut.
  final XrayEntrance entrance;

  /// The container's [ContainerConfig.secondObfuscation] instead of the set
  /// its config carries. Never cut.
  final bool secondSet;

  /// Through the container's [ContainerConfig.spareEntry] instead of its first
  /// entry. Never cut nor on the second set.
  final bool viaSpareEntry;

  /// The same way in on the set its config carries.
  ConnectionVariant get onOwnSet => ConnectionVariant(
    serverId: serverId,
    containerName: containerName,
    endpoint: endpoint,
    cutHandshake: cutHandshake,
    entrance: entrance,
    viaSpareEntry: viaSpareEntry,
  );

  /// Null for the one the config carries.
  int? get endpointPort => switch (endpoint) {
    final String port => int.tryParse(port),
    null => null,
  };

  /// One string so the last working variant is one preference. Parts past the
  /// third only appear for a way in that differs from the container's own.
  String encode() => <String>[
    serverId,
    containerName,
    endpoint ?? '',
    if (cutHandshake) _cut,
    if (secondSet) _second,
    if (entrance != XrayEntrance.main) entrance.name,
    if (viaSpareEntry) _spare,
  ].join('|');

  static const String _cut = 'cut';
  static const String _second = 'second';
  static const String _spare = 'spare';

  static ConnectionVariant? decode(String? stored) {
    if (stored == null) return null;
    final parts = stored.split('|');
    if (parts.length < 3) return null;
    if (parts[0].isEmpty || parts[1].isEmpty) return null;
    final flags = parts.skip(3).toList();
    final viaSpareEntry = flags.isNotEmpty && flags.last == _spare;
    if (viaSpareEntry) flags.removeLast();
    if (flags.length > 1) return null;
    final flag = flags.firstOrNull;
    final entrance = XrayEntrance.values
        .where((entrance) => entrance != XrayEntrance.main)
        .where((entrance) => entrance.name == flag)
        .firstOrNull;
    if (flag != null && flag != _cut && flag != _second && entrance == null) {
      return null;
    }
    return ConnectionVariant(
      serverId: parts[0],
      containerName: parts[1],
      endpoint: parts[2].isEmpty ? null : parts[2],
      cutHandshake: flag == _cut,
      entrance: entrance ?? XrayEntrance.main,
      secondSet: flag == _second,
      viaSpareEntry: viaSpareEntry,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ConnectionVariant &&
      other.serverId == serverId &&
      other.containerName == containerName &&
      other.endpoint == endpoint &&
      other.cutHandshake == cutHandshake &&
      other.entrance == entrance &&
      other.secondSet == secondSet &&
      other.viaSpareEntry == viaSpareEntry;

  @override
  int get hashCode => Object.hash(
    serverId,
    containerName,
    endpoint,
    cutHandshake,
    entrance,
    secondSet,
    viaSpareEntry,
  );

  @override
  String toString() => 'ConnectionVariant(${encode()})';
}

/// Whether [variant] is what [server] connects by when nobody walks its ways
/// in. The port is left out, as every connect may draw another.
bool isChosenWay(ConnectionVariant variant, Server server) {
  final chosen = server.defaultContainer;
  if (chosen == null ||
      variant.serverId != server.id ||
      variant.containerName != chosen.containerName) {
    return false;
  }
  return !variant.cutHandshake &&
      !variant.secondSet &&
      !variant.viaSpareEntry &&
      variant.entrance == chosenEntranceOf(chosen);
}

/// What [server] connects by when nobody walks its ways in, entering by
/// [endpoint]. Null with nothing to connect by.
ConnectionVariant? chosenWayOf(Server server, {String? endpoint}) {
  final chosen = server.defaultContainer;
  if (chosen == null || !chosen.isConnectable) return null;
  return ConnectionVariant(
    serverId: server.id,
    containerName: chosen.containerName,
    endpoint: endpoint,
    entrance: chosenEntranceOf(chosen),
  );
}

XrayEntrance chosenEntranceOf(ContainerConfig container) =>
    switch (container.protocolConfig) {
      XrayProtocolConfig(:final clientConfig?) => clientConfig.chosen,
      _ => XrayEntrance.main,
    };

/// The servers of [servers] a walk from [active] may try under its
/// [Server.fallbackScope], in list order. Every one of them without [active].
List<Server> serversWithinFallback(
  List<Server> servers,
  ServerCatalog catalog,
  Server? active,
) {
  if (active == null) return servers;
  final within = switch (active.fallbackScope) {
    FallbackScope.list => null,
    FallbackScope.group => {
      active.id,
      ...?catalog.groupOf(active.id)?.serverIds,
    },
    FallbackScope.server => {active.id},
  };
  if (within == null) return servers;
  return [
    for (final server in servers)
      if (within.contains(server.id)) server,
  ];
}

/// In trying order: the last good way in if it leads into the active server,
/// the active server (chosen container first, XRay ahead), then the rest. A
/// system container is left out unless chosen: its first raise asks the person.
List<ConnectionVariant> orderConnectionVariants(
  List<Server> servers, {
  String? activeServerId,
  ConnectionVariant? lastGood,
  List<int> Function(ContainerConfig container)? entrancesOf,
  bool Function(ContainerConfig container)? cutsHandshake,
  Set<ConnectionVariant> answered = const <ConnectionVariant>{},
  Set<ConnectionVariant> struck = const <ConnectionVariant>{},
  // Off lists every container once, for a probe that asks the server itself.
  bool chains = true,
}) {
  final ordered = <ConnectionVariant>[
    for (final server in _serversInOrder(servers, activeServerId))
      // A struck way in waits behind its own server's rest, never another's.
      ..._struckLast(
        _variantsOf(
          server,
          entrancesOf,
          cutsHandshake,
          answered,
          active: server.id == activeServerId,
          chains: chains,
        ),
        struck,
      ),
  ];
  // Another server would overrule the one chosen.
  final index =
      lastGood == null ||
          (activeServerId != null && lastGood.serverId != activeServerId)
      ? -1
      : ordered.indexOf(lastGood);
  if (index <= 0) return ordered;
  return <ConnectionVariant>[
    ordered[index],
    for (var position = 0; position < ordered.length; position++)
      if (position != index) ordered[position],
  ];
}

List<ConnectionVariant> _struckLast(
  List<ConnectionVariant> variants,
  Set<ConnectionVariant> struck,
) => <ConnectionVariant>[
  for (final variant in variants)
    if (!struck.contains(variant)) variant,
  for (final variant in variants)
    if (struck.contains(variant)) variant,
];

List<Server> _serversInOrder(List<Server> servers, String? activeServerId) {
  final active = <Server>[
    for (final server in servers)
      if (server.id == activeServerId) server,
  ];
  if (active.isEmpty) return servers;
  return <Server>[
    ...active,
    for (final server in servers)
      if (server.id != activeServerId) server,
  ];
}

List<ConnectionVariant> _variantsOf(
  Server server,
  List<int> Function(ContainerConfig container)? entrancesOf,
  bool Function(ContainerConfig container)? cutsHandshake,
  Set<ConnectionVariant> answered, {
  required bool active,
  required bool chains,
}) {
  final connectable = <ContainerConfig>[
    for (final container in server.containers)
      if (container.isConnectable) container,
  ];
  final chosen = <ContainerConfig>[
    for (final container in connectable)
      if (container.containerName == server.defaultContainer?.containerName &&
          (active || !_runsInSystem(container)))
        container,
  ];
  // Past the chosen chain the server would see the device's own address.
  if (chains && server.defaultContainer?.clientEntry != null) {
    connectable.removeWhere((container) => container.clientEntry == null);
  }
  // `List.sort` is only stable for short lists, so the order is written out.
  final rest = <ContainerConfig>[
    for (final container in connectable)
      if (!chosen.contains(container) && _isXray(container)) container,
    for (final container in connectable)
      if (!chosen.contains(container) &&
          !_isXray(container) &&
          !_runsInSystem(container))
        container,
  ];

  return <ConnectionVariant>[
    for (final container in <ContainerConfig>[...chosen, ...rest])
      ..._withTwins(
        _entrancesOf(server, container, entrancesOf, answered),
        spare: chains && container.throughSpareEntry != null,
        cut: cutsHandshake?.call(container) ?? false,
        second: container.secondObfuscation != null,
      ),
  ];
}

List<ConnectionVariant> _withTwins(
  List<ConnectionVariant> entrances, {
  required bool spare,
  required bool cut,
  required bool second,
}) => <ConnectionVariant>[
  ...entrances,
  if (spare)
    for (final entrance in entrances)
      ConnectionVariant(
        serverId: entrance.serverId,
        containerName: entrance.containerName,
        endpoint: entrance.endpoint,
        entrance: entrance.entrance,
        viaSpareEntry: true,
      ),
  if (second)
    for (final entrance in entrances)
      if (entrance.entrance == XrayEntrance.main)
        ConnectionVariant(
          serverId: entrance.serverId,
          containerName: entrance.containerName,
          endpoint: entrance.endpoint,
          secondSet: true,
        ),
  if (cut)
    for (final entrance in entrances)
      if (entrance.entrance == XrayEntrance.main)
        ConnectionVariant(
          serverId: entrance.serverId,
          containerName: entrance.containerName,
          endpoint: entrance.endpoint,
          cutHandshake: true,
        ),
];

/// Confirmed ones first, as a probe answers in milliseconds where a tunnel costs
/// a timeout. Silence never pushes one back: it is what a blocked port sounds
/// like.
List<ConnectionVariant> _entrancesOf(
  Server server,
  ContainerConfig container,
  List<int> Function(ContainerConfig container)? entrancesOf,
  Set<ConnectionVariant> answered,
) {
  final entrances = <ConnectionVariant>[
    for (final port in entrancesOf?.call(container) ?? const <int>[])
      ConnectionVariant(
        serverId: server.id,
        containerName: container.containerName,
        endpoint: '$port',
      ),
    ConnectionVariant(
      serverId: server.id,
      containerName: container.containerName,
    ),
  ];
  final client = switch (container.protocolConfig) {
    XrayProtocolConfig(:final clientConfig) => clientConfig,
    _ => null,
  };
  for (final entrance in XrayEntrance.values) {
    if (entrance == XrayEntrance.main || client?.documentOf(entrance) == null) {
      continue;
    }
    final beside = ConnectionVariant(
      serverId: server.id,
      containerName: container.containerName,
      entrance: entrance,
    );
    if (client?.chosen == entrance) {
      entrances.insert(0, beside);
    } else {
      entrances.add(beside);
    }
  }
  if (answered.isEmpty) return entrances;
  return <ConnectionVariant>[
    for (final entrance in entrances)
      if (answered.contains(entrance)) entrance,
    for (final entrance in entrances)
      if (!answered.contains(entrance)) entrance,
  ];
}

bool _runsInSystem(ContainerConfig container) =>
    container.container?.protocol.runsInSystem ?? false;

bool _isXray(ContainerConfig container) =>
    switch (container.container?.protocol) {
      VpnProtocol.xray || VpnProtocol.ssXray => true,
      _ => false,
    };
