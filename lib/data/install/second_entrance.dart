import 'dart:math';

import '../../core/ip/subnet.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/port_range_codec.dart';
import '../ssh/ssh_session.dart';
import 'container_defaults.dart';
import 'patch_host_hooks.dart';

List<ContainerConfig> awgEntrancesOf(Server server) => [
  for (final container in server.tunnelContainers)
    if (container.container?.protocol == VpnProtocol.awg) container,
];

/// Prefers the default container, the one the connect button points at.
ContainerConfig? firstEntranceOf(Server server) {
  final entrances = [
    for (final container in awgEntrancesOf(server))
      if (container.container != DockerContainer.awgAlt) container,
  ];
  for (final container in entrances) {
    if (container.containerName == server.defaultContainerName) {
      return container;
    }
  }
  return entrances.firstOrNull;
}

/// The spare entrance is left out while a first one exists: the connect button
/// must not move to the door kept for when the first fails.
List<ContainerConfig> defaultContainerChoices(Server server) {
  final spareIsSecond = firstEntranceOf(server) != null;
  return [
    for (final container in server.tunnelContainers)
      if (container.isConnectable &&
          !(spareIsSecond && container.container == DockerContainer.awgAlt))
        container,
  ];
}

ContainerConfig? secondEntranceOf(Server server) {
  for (final container in awgEntrancesOf(server)) {
    if (container.container == DockerContainer.awgAlt) return container;
  }
  return null;
}

/// The first entrance when [containerName] is empty. Null when it matches
/// nothing, as that entrance has been removed.
ContainerConfig? awgEntranceOf(Server? server, {String? containerName}) {
  if (server == null) return null;
  final entrances = awgEntrancesOf(server);
  if (containerName == null || containerName.isEmpty) {
    return entrances.firstOrNull;
  }
  for (final container in entrances) {
    if (container.containerName == containerName) return container;
  }
  return null;
}

/// A record that knows the second entrance addresses it by its current name,
/// so a machine that still carries an older client's is moved on meeting.
Future<void> adoptSecondEntranceName(SshSession session, Server server) async {
  if (secondEntranceOf(server) != null) await adoptLegacyHost(session);
}

bool canAddSecondEntrance(Server server) =>
    server.credentials != null &&
    firstEntranceOf(server) != null &&
    secondEntranceOf(server) == null;

/// A session on the only way into a machine of ours has nowhere to move when
/// that way in goes silent, so a second one is worth offering.
bool hasOnlyOneWayIn(Server server) {
  final first = firstEntranceOf(server);
  return first != null &&
      canAddSecondEntrance(server) &&
      first.containerName == server.defaultContainerName &&
      portRangeEntrances(first).isEmpty;
}

/// The next free `/24` above the first entrance's subnet.
String nextFreeAwgSubnet(Server server) {
  final taken = <int>{
    for (final container in server.tunnelContainers)
      if (parseIpv4(_subnetOf(container) ?? '') case final int value) value,
  };

  final first =
      parseIpv4(_subnetOf(firstEntranceOf(server)) ?? '') ??
      parseIpv4(ProtocolDefaults.subnetAddress) ??
      0;
  var candidate = first + _block;
  for (var step = 0; step < _blocksSearched; step++) {
    if (!taken.contains(candidate)) return formatIpv4(candidate);
    candidate += _block;
  }
  return formatIpv4(candidate);
}

/// Only what the app knows. The machine is checked before anything is built.
String nextFreeAwgPort(Server server) {
  final taken = <int>{
    for (final container in server.containers)
      if (int.tryParse(_portOf(container) ?? '') case final int value) value,
  };

  final first =
      int.tryParse(
        _portOf(firstEntranceOf(server)) ?? ProtocolDefaults.awgPort,
      ) ??
      int.parse(ProtocolDefaults.awgPort);
  var candidate = first + 1;
  while (candidate < _highestPort && taken.contains(candidate)) {
    candidate++;
  }
  return '$candidate';
}

ContainerConfig? entranceOnSubnet(
  Server server,
  String subnet, {
  String? exceptContainer,
}) {
  final wanted = parseIpv4(subnet);
  if (wanted == null) return null;
  for (final container in server.tunnelContainers) {
    if (container.containerName == exceptContainer) continue;
    if (parseIpv4(_subnetOf(container) ?? '') == wanted) return container;
  }
  return null;
}

/// A fresh obfuscation set, otherwise one filter would block both entrances.
Future<Map<String, Object?>> secondEntranceParameters(
  Server server, {
  Random? random,
}) async => {
  ...await newContainerParameters(
    DockerContainer.awgAlt,
    port: nextFreeAwgPort(server),
    random: random,
  ),
  ConfigKeys.subnetAddress: nextFreeAwgSubnet(server),
};

/// What a protocol joining [server] starts from. A taken default subnet is
/// replaced, as two tunnels on one hand out the same addresses.
Future<Map<String, Object?>> addedContainerParameters(
  Server server,
  DockerContainer container, {
  Random? random,
}) async {
  if (container == DockerContainer.awgAlt) {
    return secondEntranceParameters(server, random: random);
  }
  final parameters = await newContainerParameters(container, random: random);
  final subnet = readString(parameters, ConfigKeys.subnetAddress);
  final taken =
      subnet != null &&
      entranceOnSubnet(server, subnet, exceptContainer: container.wireName) !=
          null;
  return taken
      ? {...parameters, ConfigKeys.subnetAddress: nextFreeAwgSubnet(server)}
      : parameters;
}

const int _block = 256;
const int _blocksSearched = 254;
const int _highestPort = 65535;

String? _subnetOf(ContainerConfig? container) => container == null
    ? null
    : readString(container.protocolConfig.server, ConfigKeys.subnetAddress);

String? _portOf(ContainerConfig? container) => container == null
    ? null
    : readString(container.protocolConfig.server, ConfigKeys.port) ??
          readInt(container.protocolConfig.server, ConfigKeys.port)?.toString();
