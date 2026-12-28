import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/service/service_container.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/xray_settings.dart';
import '../ssh/access_key.dart';
import '../ssh/container_runtime.dart';
import '../ssh/host_checks.dart';
import '../ssh/private_key.dart';
import '../ssh/script_registry.dart';
import '../ssh/script_vars.dart';
import '../ssh/ssh_session.dart';
import 'clients_table.dart';
import 'container_startup.dart';
import 'container_scan.dart';
import 'data_volume.dart';
import 'docker_output.dart';
import 'freebsd_host.dart';
import 'image_architecture.dart';
import 'install_output.dart';
import 'install_scripts.dart';
import 'install_step.dart';
import 'package_manager_wait.dart';
import 'second_entrance.dart';
import 'server_maintenance.dart';
import 'tunnel_readiness.dart';
import 'issue_access.dart';
import 'server_patch.dart';

const AppLogger _logger = AppLogger('install');

/// Runs the install pipeline over one open SSH session and reports every step.
final class ServerInstaller implements CancellableInstall {
  ServerInstaller(
    this._session, {
    this.scripts = const ScriptRegistry(),
    this.patches = const ServerPatchRegistry(),
    this.patchRunner = const ServerPatchRunner(),
    this.login,
    this.retryDelay = const Duration(seconds: 10),
    this.packageManagerAttempts = 30,
    this.output,
  }) : _scripts = InstallScripts(_session, scripts, output);

  final SshSession _session;
  final InstallScripts _scripts;

  /// Hears the scripts that print no secret: Docker, the host, the image and
  /// the firewall, never `configure_container.sh` with its keys.
  final InstallOutput? output;

  /// Opens a second session to prove a new key before it replaces the
  /// password. Null leaves the key step out of the plan.
  final AccessKeyLogin? login;

  final ScriptRegistry scripts;
  final ServerPatchRegistry patches;
  final ServerPatchRunner patchRunner;
  final Duration retryDelay;
  final int packageManagerAttempts;

  final InstallCancellation _cancellation = InstallCancellation();

  @override
  void cancel() => _cancellation.cancel();

  /// [alreadyIssued] names containers the app already holds an access for.
  /// [keepDataVolume] is a rebuild in place. [patchSettings] are what each patch
  /// kept when last applied, as one applied without them reads «off».
  Stream<InstallProgress> installServer({
    required String hostName,
    required ServerCredentials credentials,
    required DockerContainer container,
    required ProtocolConfig serverConfig,
    Set<ServerPatchId> requestedPatches = const {},
    Map<ServerPatchId, Map<String, Object?>> patchSettings = const {},
    Set<DockerContainer> alreadyIssued = const {},
    bool issueAccessKey = false,
    bool keepDataVolume = false,
  }) async* {
    final wantsAccessKey =
        issueAccessKey &&
        login != null &&
        !isPrivateKey(credentials.secretData);
    var plan = installPlanFor(container, withAccessKey: wantsAccessKey);
    var step = InstallStep.checkAccess;
    var appliedPatches = const <ServerPatchId, Map<String, Object?>>{};
    var access = credentials;
    String? accessKey;
    AppFailure? accessKeyFailure;

    try {
      yield InstallRunning(plan, step);
      await _scripts.checkAccess(credentials.userName);
      _ensureRunning();

      step = InstallStep.checkServer;
      yield InstallRunning(plan, step);
      // Before `hostKindOf`: FreeBSD has an `/etc/os-release` too.
      final system = await _session.hostSystem();
      final onFreeBsd = system == HostSystem.freeBsd;
      if (system == HostSystem.unsupported) {
        throw const ServerFailure(ServerFailureReason.unsupportedSystem);
      }
      if (onFreeBsd) {
        if (container != DockerContainer.awg2) {
          throw const ServerFailure(ServerFailureReason.needsDocker);
        }
        requireFreeBsdObfuscation(serverConfig.server);
        if (requestedPatches.isNotEmpty) {
          _logger.info('Patches need Docker; FreeBSD installs without them');
        }
        plan = freeBsdInstallPlan(withAccessKey: wantsAccessKey);
        yield InstallRunning(plan, step);
      }
      final host = onFreeBsd ? null : await hostKindOf(_session);
      if (host == HostKind.packageManaged) {
        await for (final busy in waitForPackageManager(
          _session,
          scripts,
          plan: plan,
          step: step,
          attempts: packageManagerAttempts,
          retryDelay: retryDelay,
          cancellation: _cancellation,
        )) {
          yield busy;
        }
      }

      final installed = (await scanServer(_session)).containers;
      _ensureRunning();

      var config = serverConfig;
      final alreadyRunning = installed
          .where((entry) => entry.container == container)
          .firstOrNull;
      final installedConfig = alreadyRunning == null
          ? null
          : await readInstalledConfig(_session, alreadyRunning);
      _ensureRunning();

      var vars = const <String, String>{};

      if (installedConfig != null) {
        plan = clientOnlyPlanWith(accessKey: wantsAccessKey);
        config = installedConfig;
      } else if (onFreeBsd) {
        await checkFreeBsdHost(_session, scripts);
        _ensureRunning();
        vars = <String, String>{
          ...baseVars(hostName: hostName, container: container),
          ...protocolVars(container, config),
        };

        step = InstallStep.installPackages;
        yield InstallRunning(plan, step);
        output?.startStep();
        final packages = await _scripts.freeBsd(
          FreeBsdScript.installPackages,
          vars,
          shown: true,
        );
        raiseDockerFailure(
          freeBsdPackagesFailure(packages.output),
          'pkg did not install AmneziaWG',
          packages.output,
        );
        _ensureRunning();

        step = InstallStep.checkPort;
        yield InstallRunning(plan, step);
        await checkPortIsFree(
          _session,
          port: _portOf(container, config),
          transportProto: 'udp',
        );
        _ensureRunning();

        step = InstallStep.configureContainer;
        yield InstallRunning(plan, step);
        final configured = await _session.runScriptInContainer(
          container.wireName,
          replaceVars(await scripts.freeBsd(FreeBsdScript.configure), vars),
        );
        if (containerScriptError(configured.output) case final String refusal) {
          _logger.warning('FreeBSD configure refused: $refusal');
          throw const ServerFailure(ServerFailureReason.containerRefused);
        }
        _ensureRunning();

        step = InstallStep.setupFirewall;
        yield InstallRunning(plan, step);
        output?.startStep();
        await _scripts.freeBsd(FreeBsdScript.setupFirewall, vars, shown: true);
        _ensureRunning();
      } else {
        await checkImageMachine(_session, scriptFolder(container));
        _ensureRunning();

        // Before Docker, otherwise a machine without TUN fails nowhere.
        if (container.needsTunDevice) {
          await checkTunDevice(_session);
          _ensureRunning();
        }

        vars = <String, String>{
          ...baseVars(hostName: hostName, container: container),
          ...protocolVars(container, config),
        };

        step = InstallStep.installDocker;
        yield InstallRunning(plan, step);
        output?.startStep();
        await _scripts.ensureDocker(
          host,
          vars,
          needsModernKernel:
              container == DockerContainer.awg2 ||
              container == DockerContainer.awgAlt,
        );
        _ensureRunning();

        if (container.publishesPort) {
          step = InstallStep.checkPort;
          yield InstallRunning(plan, step);
          final published = _publishedPorts(container, config);
          // A leftover of an interrupted attempt holds the port until `buildContainer` removes it.
          if (alreadyRunning?.port != published.first.port) {
            for (final (:port, :transport) in published) {
              await checkPortIsFree(
                _session,
                port: port,
                transportProto: transport,
              );
            }
          }
          _ensureRunning();
        }

        step = InstallStep.prepareHost;
        yield InstallRunning(plan, step);
        await _scripts.prepareHost(vars);
        _ensureRunning();

        step = InstallStep.buildContainer;
        yield InstallRunning(plan, step);
        output?.startStep();
        await _scripts.shared(SharedScript.removeContainer, vars);
        if (!keepDataVolume) await removeDataVolume(_session, container);
        final folder = '/opt/amnezia/${container.wireName}';
        await _scripts.replaceDockerfile(
          folder,
          await scripts.dockerfileFor(container),
        );

        // Old sources go first, otherwise they are compiled with the new ones.
        final sources = await scripts.buildContextOf(container);
        if (sources.isNotEmpty) {
          final directories = {
            for (final path in sources.keys)
              '$folder/${path.substring(0, path.lastIndexOf('/'))}',
          };
          await _session.run(
            'sudo rm -rf $folder/src && mkdir -p ${directories.join(' ')}',
          );
          for (final entry in sources.entries) {
            await _session.uploadFile(
              '$folder/${entry.key}',
              utf8.encode(entry.value),
            );
          }
        }

        // Without swap, a 1 GB machine kills the build halfway.
        final borrowsMemory = sources.isNotEmpty;
        if (borrowsMemory) {
          await _scripts.shared(SharedScript.ensureBuildMemory, vars);
        }
        try {
          await _scripts.buildImage(vars);
        } finally {
          if (borrowsMemory) {
            await _scripts.shared(SharedScript.releaseBuildMemory, vars);
          }
        }
        _ensureRunning();

        step = InstallStep.runContainer;
        yield InstallRunning(plan, step);
        output?.startStep();
        final started = await _scripts.forContainer(
          ContainerScript.runContainer,
          container,
          vars,
          shown: true,
        );
        raiseDockerFailure(
          containerRunFailure(started.output),
          'The container did not start',
          started.output,
        );
        _ensureRunning();

        step = InstallStep.configureContainer;
        yield InstallRunning(plan, step);
        final configured = await _session.runScriptInContainer(
          container.wireName,
          replaceVars(
            await scripts.forContainer(
              ContainerScript.configureContainer,
              container,
            ),
            vars,
          ),
        );
        if (containerMissingFailure(configured.output, container.wireName)
            case final AppFailure failure) {
          await _noteContainerLog(container.wireName);
          throw failure;
        }
        if (containerScriptError(configured.output) case final String refusal) {
          _logger.warning('${container.wireName} refused: $refusal');
          throw const ServerFailure(ServerFailureReason.containerRefused);
        }
        _ensureRunning();

        step = InstallStep.setupFirewall;
        yield InstallRunning(plan, step);
        output?.startStep();
        await _scripts.secureHost(vars);
        _ensureRunning();
      }

      if (login case final AccessKeyLogin login when wantsAccessKey) {
        step = InstallStep.issueAccessKey;
        yield InstallRunning(plan, step);
        (access, accessKey, accessKeyFailure) = await _issueAccessKey(
          credentials,
          login,
        );
        _ensureRunning();
      }

      if (installedConfig == null && onFreeBsd) {
        step = InstallStep.startTunnel;
        yield InstallRunning(plan, step);
        output?.startStep();
        await _scripts.freeBsd(FreeBsdScript.startTunnel, vars, shown: true);
        await awaitTunnelInterface(session: _session, container: container);
        _ensureRunning();
      } else if (installedConfig == null) {
        step = InstallStep.startContainer;
        yield InstallRunning(plan, step);
        await runContainerStartup(
          _session,
          container: container.wireName,
          script: replaceVars(
            await scripts.forContainer(ContainerScript.startup, container),
            vars,
          ),
        );
        if (container.protocol == VpnProtocol.awg ||
            container.protocol == VpnProtocol.wireGuard) {
          await awaitTunnelInterface(session: _session, container: container);
        }
        _ensureRunning();

        step = InstallStep.applyPatches;
        yield InstallRunning(plan, step);
        appliedPatches = await _applyPatches(container, config, {
          for (final id in {
            ...requestedPatches,
            ...patchesInstalledWith(container.protocol),
          })
            id: patchSettings[id] ?? const {},
        });
        _ensureRunning();
      }

      step = InstallStep.issueClientConfig;
      yield InstallRunning(plan, step);
      final containers = <ContainerConfig>[
        ContainerConfig(
          containerName: container.wireName,
          protocolConfig: await _issueAndRegister(container, hostName, config),
          patches: appliedPatches,
        ),
      ];

      containers.addAll(
        await _issueForOthers(installed, container, hostName, alreadyIssued),
      );

      yield InstallSucceeded(
        Server(
          id: newServerId(),
          name: hostName,
          hostName: hostName,
          containers: containers,
          defaultContainerName: container.wireName,
          credentials: access,
          accessKey: accessKey,
        ),
        accessKeyFailure: accessKeyFailure,
      );
    } on InstallationCancelled {
      yield const InstallCancelled();
    } on AppFailure catch (failure) {
      yield InstallFailed(plan, step, failure);
    }
  }

  /// Adds the machine as it stands: every protocol already on it gets an
  /// access of its own, and one running nothing comes back empty.
  Stream<InstallProgress> adoptServer({
    required String hostName,
    required ServerCredentials credentials,
    bool issueAccessKey = false,
  }) async* {
    final wantsAccessKey =
        issueAccessKey &&
        login != null &&
        !isPrivateKey(credentials.secretData);
    var plan = clientOnlyPlanWith(accessKey: wantsAccessKey);
    var step = InstallStep.checkAccess;
    var access = credentials;
    String? accessKey;
    AppFailure? accessKeyFailure;

    try {
      yield InstallRunning(plan, step);
      await _scripts.checkAccess(credentials.userName);
      _ensureRunning();

      step = InstallStep.checkServer;
      yield InstallRunning(plan, step);
      final scan = await scanServer(_session);
      final issuable = await readIssuable(_session, scan.containers);
      _ensureRunning();
      if (issuable.isEmpty && scan.services.isEmpty) {
        plan = [
          for (final planned in plan)
            if (planned != InstallStep.issueClientConfig) planned,
        ];
        yield InstallRunning(plan, step);
      }

      if (login case final AccessKeyLogin login when wantsAccessKey) {
        step = InstallStep.issueAccessKey;
        yield InstallRunning(plan, step);
        (access, accessKey, accessKeyFailure) = await _issueAccessKey(
          credentials,
          login,
        );
        _ensureRunning();
      }

      var containers = const <ContainerConfig>[];
      var services = const <InstalledService>[];
      if (plan.contains(InstallStep.issueClientConfig)) {
        step = InstallStep.issueClientConfig;
        yield InstallRunning(plan, step);
        containers = await _issueFor(issuable, hostName);
        services = scan.services;
      }

      final server = await withInstalledServices(
        session: _session,
        server: Server(
          id: newServerId(),
          name: hostName,
          hostName: hostName,
          containers: containers,
          credentials: access,
          accessKey: accessKey,
        ),
        services: services,
      );
      yield InstallSucceeded(switch (defaultContainerChoices(server)
          .firstOrNull) {
        final ContainerConfig first => server.withDefaultContainer(
          first.containerName,
        ),
        null => server,
      }, accessKeyFailure: accessKeyFailure);
    } on InstallationCancelled {
      yield const InstallCancelled();
    } on AppFailure catch (failure) {
      yield InstallFailed(plan, step, failure);
    }
  }

  /// Fills in the client half of a server that was imported without one.
  Stream<InstallProgress> completeServer(
    Server server,
    DockerContainer container,
  ) async* {
    const plan = clientOnlyPlan;
    var step = InstallStep.checkAccess;

    try {
      final credentials = server.credentials;
      if (credentials == null) {
        throw const ConfigFailure(ConfigFailureReason.missing);
      }

      yield const InstallRunning(plan, InstallStep.checkAccess);
      await _scripts.checkAccess(credentials.userName);
      _ensureRunning();

      step = InstallStep.checkServer;
      yield const InstallRunning(plan, InstallStep.checkServer);
      final installed = (await scanServer(_session)).containers;
      final running = installed
          .where((entry) => entry.container == container)
          .firstOrNull;
      final installedConfig = running == null
          ? null
          : await readInstalledConfig(_session, running);
      if (installedConfig == null) {
        throw const ServerFailure(ServerFailureReason.containerMissing);
      }
      _ensureRunning();

      step = InstallStep.issueClientConfig;
      yield const InstallRunning(plan, InstallStep.issueClientConfig);
      final issued = await _issueAndRegister(
        container,
        server.hostName,
        installedConfig,
      );

      yield InstallSucceeded(
        server.withContainer(
          ContainerConfig(
            containerName: container.wireName,
            protocolConfig: issued,
          ),
        ),
      );
    } on InstallationCancelled {
      yield const InstallCancelled();
    } on AppFailure catch (failure) {
      yield InstallFailed(plan, step, failure);
    }
  }

  /// Issues for the host's other containers too, keeping one server entry per
  /// machine. Ones already held are skipped, or their peer is orphaned.
  Future<List<ContainerConfig>> _issueForOthers(
    List<InstalledContainer> installed,
    DockerContainer requested,
    String hostName,
    Set<DockerContainer> alreadyIssued,
  ) async => _issueFor(
    await readIssuable(_session, [
      for (final entry in installed)
        if (entry.container != requested &&
            !alreadyIssued.contains(entry.container))
          entry,
    ]),
    hostName,
  );

  Future<List<ContainerConfig>> _issueFor(
    List<(DockerContainer, ProtocolConfig)> issuable,
    String hostName,
  ) async => [
    for (final (container, serverConfig) in issuable)
      ContainerConfig(
        containerName: container.wireName,
        protocolConfig: await _issueAndRegister(
          container,
          hostName,
          serverConfig,
        ),
      ),
  ];

  /// A machine that refuses the key keeps its password, so this never fails
  /// the run.
  Future<(ServerCredentials, String?, AppFailure?)> _issueAccessKey(
    ServerCredentials credentials,
    AccessKeyLogin login,
  ) async {
    try {
      final key = await issueAndVerifyAccessKey(
        session: _session,
        credentials: credentials,
        login: login,
        scripts: scripts,
      );
      return (
        credentials.copyWith(secretData: key.privateKeyPem),
        key.publicLine,
        null,
      );
    } on AppFailure catch (failure, stackTrace) {
      _logger.failure(
        'The machine kept its password: no key was issued',
        failure,
        stackTrace,
      );
      return (credentials, null, failure);
    }
  }

  Future<ProtocolConfig> _issueAndRegister(
    DockerContainer container,
    String hostName,
    ProtocolConfig serverConfig,
  ) async => (await issueAndRegisterClient(
    session: _session,
    scripts: scripts,
    container: container,
    hostName: hostName,
    serverConfig: serverConfig,
    name: adminClientName(),
    now: DateTime.now(),
  )).config;

  /// A failed patch does not fail the install: the runner has rolled it back.
  Future<Map<ServerPatchId, Map<String, Object?>>> _applyPatches(
    DockerContainer container,
    ProtocolConfig config,
    Map<ServerPatchId, Map<String, Object?>> requested,
  ) async {
    final applied = <ServerPatchId, Map<String, Object?>>{};
    for (final MapEntry(key: id, value: settings) in requested.entries) {
      final patch = patches.byId(id);
      if (patch == null || !patch.containers.contains(container)) continue;
      try {
        applied[id] = await patchRunner.apply(
          patch,
          ServerPatchContext(
            session: _session,
            container: ContainerConfig(
              containerName: container.wireName,
              protocolConfig: config,
              patches: requested,
            ),
            docker: container,
            settings: settings,
          ),
        );
      } on AppFailure catch (failure, stackTrace) {
        _logger.failure(
          'Patch ${id.wireName} was not applied',
          failure,
          stackTrace,
        );
      }
    }
    return applied;
  }

  /// Logs why the container stopped, which `docker exec` does not say.
  Future<void> _noteContainerLog(String containerName) async {
    final result = await _session.run(
      'sudo docker logs --tail 50 $containerName 2>&1',
    );
    final tail = dockerFailureTail(result.output);
    if (tail.isNotEmpty) {
      _logger.warning('$containerName stopped:\n${tail.join('\n')}');
    }
  }

  void _ensureRunning() {
    _cancellation.ensureRunning();
  }
}

String _portOf(DockerContainer container, ProtocolConfig config) =>
    readString(config.server, ConfigKeys.port) ??
    (container.protocol == VpnProtocol.awg
        ? ProtocolDefaults.awgPort
        : ProtocolDefaults.wireGuardPort);

/// What `run_container.sh` publishes, the main port first. XRay holds UDP
/// only where something listens on it, or AmneziaWG on `443/udp` would read
/// as a taken port (#3371).
List<({String port, String transport})> _publishedPorts(
  DockerContainer container,
  ProtocolConfig config,
) {
  if (container.protocol != VpnProtocol.xray) {
    return [(port: _portOf(container, config), transport: 'udp')];
  }
  return [
    (port: '${xrayMainPortOf(config.server)}', transport: 'tcp'),
    for (final port in xrayUdpPublished(config.server))
      (port: '$port', transport: 'udp'),
  ];
}

/// A running container without its server config is a stopped install, not
/// a protocol to hand out.
Future<List<(DockerContainer, ProtocolConfig)>> readIssuable(
  SshSession session,
  List<InstalledContainer> installed,
) async => [
  for (final entry in installed)
    if (_isInstallable(entry.container))
      if (await readInstalledConfig(session, entry)
          case final ProtocolConfig serverConfig)
        (entry.container, serverConfig),
];

/// What a machine already serves, which [ServerInstaller.adoptServer] adds.
@immutable
final class ServerFindings {
  const ServerFindings({this.protocols = const [], this.services = const []});

  static const ServerFindings none = ServerFindings();

  final List<DockerContainer> protocols;
  final List<ServiceContainer> services;

  bool get isEmpty => protocols.isEmpty && services.isEmpty;
}

Future<ServerFindings> findServing(SshSession session) async {
  final scan = await scanServer(session);
  return ServerFindings(
    protocols: [
      for (final (container, _) in await readIssuable(session, scan.containers))
        container,
    ],
    services: [for (final found in scan.services) found.service],
  );
}

bool _isInstallable(DockerContainer container) =>
    container.protocol == VpnProtocol.awg ||
    container.protocol == VpnProtocol.wireGuard ||
    container.protocol == VpnProtocol.xray;
