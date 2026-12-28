import '../../core/errors.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/device_names.dart';
import '../../domain/server/server.dart';
import '../ssh/ssh_session.dart';
import 'clients_table.dart';
import 'container_paths.dart';
import 'container_scan.dart';
import 'dns_configurator.dart';

/// XRay clients share no subnet: they meet inside a core, not on a network.
bool sharesDeviceSubnet(ContainerConfig config) =>
    switch (config.container?.protocol) {
      VpnProtocol.awg || VpnProtocol.wireGuard => true,
      _ => false,
    };

List<ContainerConfig> deviceContainersOf(Server server) => [
  for (final config in server.containers)
    if (sharesDeviceSubnet(config)) config,
];

Future<Map<String, List<ServerClient>>> readAccesses({
  required SshSession session,
  required Iterable<ContainerConfig> containers,
  required DateTime now,
}) async {
  final read = <String, DockerContainer>{
    for (final config in containers)
      if (config.container case final DockerContainer container)
        config.containerName: container,
  };
  final accesses = await Future.wait([
    for (final container in read.values)
      readClients(session: session, container: container, now: now),
  ]);
  return Map.fromIterables(read.keys, accesses);
}

DeviceNames deviceNamesOf(Map<String, List<ServerClient>> accesses) =>
    DeviceNames.of({
      for (final clients in accesses.values)
        for (final client in clients)
          client.clientId: (
            accessName: client.name,
            deviceName: client.deviceName,
          ),
    });

/// Accesses of [devices] and [alsoRead], read again whenever one changes
/// between the read and the zone written from it: a zone from the older read
/// would bring back the names another device's change has just removed.
Future<Map<String, List<ServerClient>>> readAccessesNamingDevices({
  required SshSession session,
  required List<ContainerConfig> devices,
  Iterable<ContainerConfig> alsoRead = const [],
  required DateTime now,
}) async {
  final everything = [...alsoRead, ...devices];
  if (devices.isEmpty) {
    return readAccesses(session: session, containers: everything, now: now);
  }
  final command = await _deviceSourcesCommand(session, devices);
  for (var attempt = 1; ; attempt++) {
    final read = (await session.run(command)).stdout.trimRight();
    final accesses = await readAccesses(
      session: session,
      containers: everything,
      now: now,
    );
    try {
      await _writeDeviceNames(
        session: session,
        accesses: {
          for (final device in devices)
            device.containerName: ?accesses[device.containerName],
        },
        sources: (command: command, read: read),
      );
      return accesses;
    } on ServerFailure catch (failure) {
      if (failure.reason != ServerFailureReason.changedElsewhere ||
          attempt == _deviceZoneAttempts) {
        rethrow;
      }
    }
  }
}

const int _deviceZoneAttempts = 3;

/// Every file the names and addresses come from, as one checksum.
Future<String> _deviceSourcesCommand(
  SshSession session,
  Iterable<ContainerConfig> devices,
) async {
  final runtime = await session.runtime();
  final reads = [
    for (final config in devices)
      if (config.container case final DockerContainer container)
        for (final path in [
          clientsTablePath(container),
          containerPathsOf(container).config,
        ])
          '${runtime.exec(container.wireName)} cat $path < /dev/null',
  ];
  return '{ ${reads.join('; ')}; } 2>/dev/null | cksum';
}

/// An access whose name is taken by another is left out rather than renamed.
Future<void> _writeDeviceNames({
  required SshSession session,
  required Map<String, List<ServerClient>> accesses,
  required ZoneSources sources,
}) async {
  if (accesses.isEmpty) return;

  final addresses = <String, List<String>>{
    for (final clients in accesses.values)
      for (final client in clients) client.clientId: client.addresses,
  };
  final devices = <String, List<String>>{};
  for (final entry in deviceNamesOf(accesses).named.entries) {
    final found = addresses[entry.key];
    if (found == null || found.isEmpty) continue;
    for (final name in entry.value) {
      devices[name] = found;
    }
  }
  await writeUnboundDevices(
    session: session,
    devices: devices,
    sources: sources,
  );
}

/// False when the server has no resolver to write to.
Future<bool> syncDeviceNames({
  required SshSession session,
  required Server server,
}) async {
  if (!(await scanServer(session)).hasAmneziaDns) return false;
  await readAccessesNamingDevices(
    session: session,
    devices: deviceContainersOf(server),
    now: DateTime.now(),
  );
  return true;
}
