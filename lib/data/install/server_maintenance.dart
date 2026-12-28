import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';
import '../ssh/access_key.dart';
import '../ssh/container_runtime.dart';
import '../ssh/script_registry.dart';
import '../ssh/script_vars.dart';
import '../ssh/ssh_session.dart';
import 'container_scan.dart';
import 'data_volume.dart';
import 'dns_configurator.dart';
import 'freebsd_host.dart';
import 'host_tuning.dart';
import 'managed_rules_dns.dart';
import 'second_entrance.dart';
import 'server_patch.dart';
import 'ssh_password_auth.dart';

const AppLogger _logger = AppLogger('install');

/// Waits for nothing: the connection dies with the command.
Future<void> rebootServer(SshSession session) async {
  await session.run('sudo reboot');
}

/// Takes every Amnezia and Verqis container, image, volume and `/opt` directory
/// off the server, the access key and host rules first. Failures are logged,
/// not raised, so clearing never stops halfway. True when the key was removed.
Future<bool> clearServer({
  required SshSession session,
  required ScriptRegistry scripts,
  required Server server,
  ServerPatchRegistry patches = const ServerPatchRegistry(),
  ServerPatchRunner runner = const ServerPatchRunner(),
}) async {
  var removed = false;
  if (server.accessKey case final String accessKey) {
    try {
      await session.run(sshPasswordAuthOnCommand);
      await removeAccessKey(session: session, publicLine: accessKey);
      removed = true;
    } on AppFailure catch (failure, stackTrace) {
      _logger.failure(
        'The access key was left in authorized_keys',
        failure,
        stackTrace,
      );
    }
  }

  if (await session.hostSystem() == HostSystem.freeBsd) {
    await session.runScript(await scripts.freeBsd(FreeBsdScript.clear));
    return removed;
  }

  for (final container in server.containers) {
    await _removePatchesOf(session, container, patches, runner);
  }

  await removeHostTuning(session);

  await session.runScript(
    replaceVars(
      await scripts.shared(SharedScript.removeAllContainers),
      baseVarsFor(hostName: server.hostName, containerName: ''),
    ),
  );
  return removed;
}

Future<void> _removePatchesOf(
  SshSession session,
  ContainerConfig container,
  ServerPatchRegistry patches,
  ServerPatchRunner runner,
) async {
  final docker = container.container;
  if (docker == null) return;
  for (final id in container.patches.keys) {
    final patch = patches.byId(id);
    if (patch == null) continue;
    try {
      await runner.remove(
        patch,
        ServerPatchContext(
          session: session,
          container: container,
          docker: docker,
          settings: container.settingsOfPatch(id),
        ),
      );
    } on AppFailure catch (failure, stackTrace) {
      _logger.failure(
        'Patch ${id.wireName} was left on the machine',
        failure,
        stackTrace,
      );
    }
  }
}

/// Protocol containers come back without a client half: issuing one writes to
/// the server, which a scan must not do.
Future<Server> foldScanIntoServer({
  required SshSession session,
  required Server server,
  required ServerScan scan,
}) async {
  var updated = await withInstalledServices(
    session: session,
    server: server,
    services: scan.services,
  );

  final found = <ContainerConfig>[];
  for (final installed in scan.containers) {
    final name = installed.container.wireName;
    if (updated.containers.any((entry) => entry.containerName == name)) {
      continue;
    }
    final protocolConfig = await readInstalledConfig(session, installed);
    if (protocolConfig == null) continue;
    found.add(
      ContainerConfig(containerName: name, protocolConfig: protocolConfig),
    );
  }

  if (found.isNotEmpty) {
    updated = updated.copyWith(containers: [...updated.containers, ...found]);
  }
  return updated;
}

/// What a service was set up with is read off the machine, over what the
/// entry already knew.
Future<Server> withInstalledServices({
  required SshSession session,
  required Server server,
  required List<InstalledService> services,
}) async {
  var updated = server;
  for (final installed in services) {
    final service = installed.service;
    final known = _settingsOf(updated, service.wireName);
    updated = updated.withService(
      ContainerConfig(
        containerName: service.wireName,
        protocolConfig: OpaqueProtocolConfig(
          server: {
            ...known,
            ...await readInstalledServiceSettings(session, installed),
          },
          client: const {},
          protocolName: service.settingsKey,
        ),
      ),
    );
  }
  return updated;
}

Map<String, Object?> _settingsOf(Server server, String containerName) {
  for (final container in server.containers) {
    if (container.containerName == containerName) {
      return container.serviceSettings;
    }
  }
  return const {};
}

/// Patches go first, otherwise their host half would outlive the container.
/// Names are never prefix-matched: `amnezia-awg` prefixes `amnezia-awg2`.
Future<Server> removeProtocol({
  required SshSession session,
  required ScriptRegistry scripts,
  required Server server,
  required ContainerConfig container,
  ServerPatchRegistry patches = const ServerPatchRegistry(),
  ServerPatchRunner runner = const ServerPatchRunner(),
}) async {
  // The host's one protocol: removing it is clearing the host.
  if (await session.hostSystem() == HostSystem.freeBsd) {
    await session.runScript(await scripts.freeBsd(FreeBsdScript.clear));
    return _withoutProtocol(server, container.containerName);
  }

  await _removePatchesOf(session, container, patches, runner);

  await session.runScript(
    replaceVars(
      await scripts.shared(SharedScript.removeContainer),
      baseVarsFor(
        hostName: server.hostName,
        containerName: container.containerName,
      ),
    ),
  );
  if (container.container case final DockerContainer docker) {
    await removeDataVolume(session, docker);
  }
  return _withoutProtocol(server, container.containerName);
}

/// The default moves to what is left, or nowhere once no tunnel is.
Server _withoutProtocol(Server server, String containerName) {
  final left = server.withoutContainer(containerName);
  if (server.defaultContainerName != containerName) return left;
  final next =
      defaultContainerChoices(left).firstOrNull ??
      left.tunnelContainers.firstOrNull;
  return next == null
      ? left.withoutDefaultContainer()
      : left.withDefaultContainer(next.containerName);
}

/// The image and the volume are left alone.
Future<Server> removeService({
  required SshSession session,
  required ScriptRegistry scripts,
  required Server server,
  required ServiceContainer service,
}) async {
  await requireDocker(session);
  // The volume stays, and the image would answer the set again from it.
  if (service == ServiceContainer.amneziaDns) {
    await withdrawFromAmneziaDns(session);
  }
  await session.runScript(
    replaceVars(
      await scripts.shared(SharedScript.removeContainer),
      baseVarsFor(hostName: server.hostName, containerName: service.wireName),
    ),
  );
  final pointed =
      service == ServiceContainer.amneziaDns &&
      server.dns1 == AmneziaDns.address;
  return (pointed ? server.copyWith(clearPrimaryDns: true) : server).copyWith(
    containers: [
      for (final container in server.containers)
        if (container.containerName != service.wireName) container,
    ],
  );
}
