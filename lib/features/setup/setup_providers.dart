import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/router.dart';
import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/xray_settings.dart';
import '../../data/install/clients_table.dart';
import '../../data/install/container_defaults.dart';
import '../../data/install/docker_output.dart';
import '../../data/install/image_architecture.dart';
import '../../data/install/install_foreground.dart';
import '../../data/install/install_output.dart';
import '../../data/install/install_record.dart';
import '../../data/install/install_step.dart';
import '../../data/install/second_entrance.dart';
import '../../data/install/server_installer.dart';
import '../../data/install/server_patch.dart';
import '../../data/install/service_installer.dart';
import '../../data/install/xray_configurator.dart';
import '../../data/install/xray_own_site.dart';
import '../../data/install/xray_server_apply.dart';
import '../../data/ssh/closed_keys.dart';
import '../../data/ssh/container_runtime.dart';
import '../../data/ssh/known_hosts.dart';
import '../../data/ssh/private_key.dart';
import '../../data/ssh/script_registry.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_providers.dart';
import '../../data/ssh/ssh_session.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/service/service_container.dart';
import '../home/connection_providers.dart';
import '../servers/server_maintenance_providers.dart';
import '../servers/servers_providers.dart';

part 'setup_providers.g.dart';

const AppLogger _logger = AppLogger('install');

const List<DockerContainer> installableContainers = <DockerContainer>[
  DockerContainer.awg2,
  DockerContainer.wireGuard,
  DockerContainer.xray,
];

/// Never persisted: an unfinished setup, and the password of someone else's
/// machine, must not outlive the screen.
@immutable
final class SetupDraft {
  const SetupDraft({
    this.hostName = '',
    this.port = 22,
    this.userName = 'root',
    this.secret = '',
    this.jumpHost,
    this.container = DockerContainer.awg2,
    this.serverParameters = const {},
    this.patches = defaultPatches,
    this.issueAccessKey = true,
    this.existingServerId,
    this.installed = const {},
    this.hostSystem,
    this.found = ServerFindings.none,
    this.hostKeySighting,
  });

  final String hostName;
  final int port;
  final String userName;

  /// The password or the private key, a key always open: the credentials
  /// screen opens a closed one before anything connects with it.
  final String secret;

  /// Null for a machine reached directly.
  final SshJumpHost? jumpHost;

  final DockerContainer container;
  final Map<String, Object?> serverParameters;

  /// Only switch-only patches: one driven by input has its own screen for it.
  final Set<ServerPatchId> patches;

  /// Whether the install leaves its own key and forgets the password. On by
  /// default, since that password usually opens the hosting panel too.
  final bool issueAccessKey;

  bool get canIssueAccessKey => !isPrivateKey(secret.trim());

  /// Set when adding a protocol to a stored server. The result folds into it.
  final String? existingServerId;

  /// What the stored server already runs. Empty for a new one.
  final Set<DockerContainer> installed;

  /// AmneziaWG on a machine that has it becomes the second entrance: a second
  /// `amnezia-awg2` would only be handed out the first one's access. Null when
  /// [offered] is already there.
  DockerContainer? installTarget(DockerContainer offered) {
    final target =
        offered.protocol == VpnProtocol.awg &&
            installed.any(
              (container) =>
                  container.protocol == VpnProtocol.awg &&
                  container != DockerContainer.awgAlt,
            )
        ? DockerContainer.awgAlt
        : offered;
    return installed.contains(target) ? null : target;
  }

  /// What the access check found. Null until it has run.
  final HostSystem? hostSystem;

  /// What a new machine already serves, as the access check saw it.
  final ServerFindings found;

  /// The key of a host never seen before. Any other change of the draft drops
  /// it, so a key is never trusted for an address typed after it was shown.
  final HostKeySighting? hostKeySighting;

  /// FreeBSD runs the engine as a kernel module, and a stored server's system
  /// is unknown until the installer asks, so null counts as Docker.
  bool get compilesAwgEngine =>
      container.protocol == VpnProtocol.awg &&
      compilesOnServer(scriptFolder(container)) &&
      hostSystem != HostSystem.freeBsd;

  ServerCredentials get credentials => ServerCredentials(
    userName: userName,
    secretData: secret,
    port: port,
    jumpHost: jumpHost,
  );

  ProtocolConfig get serverConfig =>
      containerConfigOf(container, serverParameters);

  SetupDraft copyWith({
    String? hostName,
    int? port,
    String? userName,
    String? secret,
    SshJumpHost? jumpHost,
    bool clearJumpHost = false,
    DockerContainer? container,
    Map<String, Object?>? serverParameters,
    Set<ServerPatchId>? patches,
    bool? issueAccessKey,
    HostSystem? hostSystem,
    ServerFindings? found,
    HostKeySighting? hostKeySighting,
  }) => SetupDraft(
    hostName: hostName ?? this.hostName,
    port: port ?? this.port,
    userName: userName ?? this.userName,
    secret: secret ?? this.secret,
    jumpHost: clearJumpHost ? null : (jumpHost ?? this.jumpHost),
    container: container ?? this.container,
    serverParameters: serverParameters ?? this.serverParameters,
    patches: patches ?? this.patches,
    issueAccessKey: issueAccessKey ?? this.issueAccessKey,
    existingServerId: existingServerId,
    installed: installed,
    hostSystem: hostSystem ?? this.hostSystem,
    found: found ?? this.found,
    hostKeySighting: hostKeySighting,
  );
}

Server? _storedServer(Ref ref, String? id) => ref
    .read(serversControllerProvider)
    .value
    ?.servers
    .where((server) => server.id == id)
    .firstOrNull;

@riverpod
class SetupController extends _$SetupController {
  @override
  SetupDraft build() => const SetupDraft();

  void updateAccess({
    String? hostName,
    int? port,
    String? userName,
    String? secret,
  }) => state = state.copyWith(
    hostName: hostName,
    port: port,
    userName: userName,
    secret: secret,
  );

  /// Null takes the bastion out, or a half-typed one would be dialled.
  void updateJumpHost(SshJumpHost? jumpHost) => state = jumpHost == null
      ? state.copyWith(clearJumpHost: true)
      : state.copyWith(jumpHost: jumpHost);

  /// Starts the wizard on a stored machine, offering a protocol it lacks.
  void startForServer(Server server) {
    final credentials = server.credentials;
    if (credentials == null) return;
    final installed = {
      for (final container in server.containers) ?container.container,
    };
    final draft = SetupDraft(
      hostName: server.hostName,
      port: credentials.port,
      userName: credentials.userName,
      secret: credentials.secretData,
      jumpHost: credentials.jumpHost,
      existingServerId: server.id,
      installed: installed,
    );
    state = draft.copyWith(
      container:
          installableContainers.map(draft.installTarget).nonNulls.firstOrNull ??
          installableContainers.first,
    );
  }

  /// Fresh obfuscation for the second entrance: two doors with one set would be
  /// one set for a filter to learn.
  Future<void> startSecondEntrance(Server server) async {
    final credentials = server.credentials;
    if (credentials == null) return;
    final parameters = await secondEntranceParameters(server);
    state = SetupDraft(
      hostName: server.hostName,
      port: credentials.port,
      userName: credentials.userName,
      secret: credentials.secretData,
      jumpHost: credentials.jumpHost,
      container: DockerContainer.awgAlt,
      serverParameters: parameters,
      existingServerId: server.id,
    );
  }

  /// Reinstalls the protocol with new parameters, for the port, which cannot be
  /// rewritten in place. Every access issued for the old one stops working.
  void startReinstall(
    Server server,
    DockerContainer container,
    Map<String, Object?> settings,
  ) {
    final credentials = server.credentials;
    if (credentials == null) return;
    state = SetupDraft(
      hostName: server.hostName,
      port: credentials.port,
      userName: credentials.userName,
      secret: credentials.secretData,
      jumpHost: credentials.jumpHost,
      container: container,
      serverParameters: Map<String, Object?>.of(settings),
      existingServerId: server.id,
    );
  }

  Future<void> chooseContainer(DockerContainer container) async {
    if (container == state.container && state.serverParameters.isNotEmpty) {
      return;
    }
    final existing = _storedServer(ref, state.existingServerId);
    final parameters = existing == null
        ? await newContainerParameters(container)
        : await addedContainerParameters(existing, container);
    if (!ref.mounted) return;
    state = state.copyWith(
      container: container,
      serverParameters: parameters,
      // Back to the defaults, or chosen patches would outlive their container.
      patches: defaultPatches,
    );
  }

  void setAccessKey({required bool wanted}) =>
      state = state.copyWith(issueAccessKey: wanted);

  void togglePatch(ServerPatchId id, {required bool wanted}) =>
      state = state.copyWith(
        patches: {
          for (final existing in state.patches)
            if (existing != id) existing,
          if (wanted) id,
        },
      );

  Future<void> regenerateParameters() async => state = state.copyWith(
    serverParameters: await newContainerParameters(
      state.container,
      port: _string(state.serverParameters[ConfigKeys.port]),
    ),
  );

  /// Takes a whole obfuscation set, leaving the port, subnet and rest alone.
  void useObfuscation(Map<String, Object?> settings) => state = state.copyWith(
    serverParameters: <String, Object?>{
      for (final entry in state.serverParameters.entries)
        if (!ConfigKeys.awgProtocolKeys.contains(entry.key))
          entry.key: entry.value,
      ...settings,
    },
  );

  /// An empty value drops the key: «not set» and «set to the default» have to
  /// be the same thing, or a config freezes today's defaults into itself.
  void updateParameter(String key, Object? value) {
    final parameters = {...state.serverParameters};
    if (isClearedSetting(key, value)) {
      parameters.remove(key);
    } else {
      parameters[key] = value;
    }
    state = state.copyWith(serverParameters: parameters);
  }

  /// Opens the keys of the draft that a passphrase closes, and answers with the
  /// credentials as they now stand.
  Future<Result<ServerCredentials>> openKeys(KeyPassphrases passphrases) async {
    try {
      final opened = await openCredentials(state.credentials, passphrases);
      if (!ref.mounted) return Result.success(opened);
      state = state.copyWith(
        secret: opened.secretData,
        jumpHost: opened.jumpHost,
      );
      return Result.success(opened);
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    }
  }

  /// True when a new machine already serves something, and is then added as
  /// it stands rather than offered a protocol.
  Future<Result<bool>> checkAccess() async {
    final adding = state.existingServerId == null;
    final hostKeys = ConfirmingHostKeys(
      await ref.read(knownHostsRepositoryProvider.future),
    );
    final checked = await verifyServerAccess(
      connect: ref.read(sshConnectProvider),
      checkHostKey: hostKeys,
      hostName: state.hostName,
      credentials: state.credentials,
      inspect: (session) async => (
        system: await session.hostSystem(),
        found: adding ? await findServing(session) : ServerFindings.none,
      ),
    );
    switch (checked) {
      case Success(value: (:final system, :final found)):
        if (ref.mounted) {
          state = state.copyWith(hostSystem: system, found: found);
        }
        return Result.success(!found.isEmpty);
      case Failure(:final failure):
        if (ref.mounted) {
          state = state.copyWith(hostKeySighting: hostKeys.sighting);
        }
        return Result.failure(failure);
    }
  }

  /// Keeps the key the access check left waiting. The next check lets it in.
  Future<void> trustHostKey() async {
    final sighting = state.hostKeySighting;
    if (sighting == null) return;
    final knownHosts = await ref.read(knownHostsRepositoryProvider.future);
    await knownHosts.trust(sighting);
    if (ref.mounted) state = state.copyWith(hostKeySighting: null);
  }

  /// A stored machine takes the new password at once: the old one is dead on
  /// the server whether or not the wizard is finished, or still open.
  Future<Result<ServerCredentials>> changeExpiredPassword(
    String newPassword,
    String? currentPassword, {
    PasswordHolder holder = PasswordHolder.server,
  }) async {
    final SetupDraft(:hostName, credentials: old, :existingServerId) = state;
    final change = ref.read(sshChangePasswordProvider);
    final servers = ref.read(serversControllerProvider.notifier);
    final changed = await changeServerPassword(
      change: change,
      knownHosts: await ref.read(knownHostsRepositoryProvider.future),
      hostName: hostName,
      credentials: old,
      newPassword: newPassword,
      currentPassword: currentPassword,
      holder: holder,
    );
    if (changed case Success(value: final credentials)) {
      // The wizard may have moved on to another machine meanwhile.
      if (ref.mounted &&
          state.hostName == hostName &&
          state.credentials == old) {
        state = state.copyWith(
          secret: credentials.secretData,
          jumpHost: credentials.jumpHost,
        );
      }
      if (existingServerId != null) {
        await servers.edit(
          existingServerId,
          (stored) => stored.credentials == old
              ? stored.copyWith(credentials: credentials)
              : stored,
        );
      }
    }
    return changed;
  }

  Future<void> forgetHostKey() async {
    final knownHosts = await ref.read(knownHostsRepositoryProvider.future);
    await knownHosts.forget(state.hostName);
  }
}

/// The wizard always creates a new entry, so this keeps a machine from being
/// listed twice.
@riverpod
bool serverAlreadyExists(Ref ref, String hostName) {
  // The local session carries an empty address too.
  if (hostName.isEmpty) return false;
  final servers =
      ref.watch(serversControllerProvider).value?.servers ?? const [];
  return servers.any((server) => server.hostName == hostName);
}

/// The key this client saw the first time it reached [hostName], or null when
/// the machine has not been visited yet.
@riverpod
Future<String?> hostFingerprint(Ref ref, String hostName) async =>
    (await ref.watch(knownHostsRepositoryProvider.future))
        .fingerprintOf(hostName);

/// What the server prints during the running installation, kept apart from
/// [InstallController] so that a chunk rebuilds only the panel.
@Riverpod(keepAlive: true)
InstallOutput installOutput(Ref ref) {
  final output = InstallOutput(mark: markDockerLine);
  ref.onDispose(output.dispose);
  return output;
}

/// Held by the application: an installation takes minutes, and leaving the
/// screen must not take the SSH session with it. One at a time.
@Riverpod(keepAlive: true)
class InstallController extends _$InstallController {
  @override
  InstallActivity build() {
    ref.onDispose(_release);
    return _interrupted() ?? const InstallActivity.idle();
  }

  InstallRecords get _records =>
      InstallRecords(ref.read(sharedPreferencesProvider));

  /// A note left by a run that never ended, read once and cleared.
  InstallActivity? _interrupted() {
    final record = _records.read();
    if (record == null) return null;
    unawaited(_records.clear());
    final target = record.target;
    if (target == null) return null;
    return InstallActivity(
      job: InstallJob(
        target: target,
        hostName: record.hostName,
        route: AppRoutes.servers,
      ),
      progress: const InstallInterrupted(),
    );
  }

  CancellableInstall? _installer;
  SshSession? _session;

  /// Kept out of the job so the job stays a value.
  Future<void> Function()? _again;

  /// From admission to the end of the cleanup, which outlives the outcome on
  /// screen: a run started before it ends would lose its note and its notice
  /// to it, so it waits.
  Future<void>? _ending;

  /// Takes the mark out of the shell once its failure has been answered.
  void dismiss() {
    if (state.isRunning) return;
    _again = null;
    state = const InstallActivity.idle();
  }

  Future<void> retry() async => _again?.call();

  Future<void> install(SetupDraft draft, InstallNotice notice) => _run(
    job: InstallJob(
      target: ProtocolInstall(draft.container),
      hostName: draft.hostName,
      route: AppRoutes.setupInstalling,
      addsServer: draft.existingServerId == null,
      serverId: draft.existingServerId,
    ),
    notice: notice,
    again: () => install(draft, notice),
    hostName: draft.hostName,
    credentials: draft.credentials,
    start: (session) {
      final installer = ServerInstaller(
        session,
        login: (credentials) =>
            openFreshSession(ref, draft.hostName, credentials),
        output: ref.read(installOutputProvider),
      );
      return (
        installer,
        installer.installServer(
          hostName: draft.hostName,
          credentials: draft.credentials,
          container: draft.container,
          serverConfig: draft.serverConfig,
          requestedPatches: draft.patches,
          alreadyIssued: _issuedOn(draft.existingServerId),
          issueAccessKey: draft.issueAccessKey && draft.canIssueAccessKey,
        ),
      );
    },
    save: (installed) => _store(draft, installed),
  );

  /// Adds a new machine without installing anything on it.
  Future<void> adopt(SetupDraft draft, InstallNotice notice) => _run(
    job: InstallJob(
      target: const ServerAdoption(),
      hostName: draft.hostName,
      route: AppRoutes.setupAdding,
      addsServer: true,
    ),
    notice: notice,
    again: () => adopt(draft, notice),
    hostName: draft.hostName,
    credentials: draft.credentials,
    start: (session) {
      final installer = ServerInstaller(
        session,
        login: (credentials) =>
            openFreshSession(ref, draft.hostName, credentials),
        output: ref.read(installOutputProvider),
      );
      return (
        installer,
        installer.adoptServer(
          hostName: draft.hostName,
          credentials: draft.credentials,
          issueAccessKey: draft.issueAccessKey && draft.canIssueAccessKey,
        ),
      );
    },
    save: (adopted) => ref
        .read(serversControllerProvider.notifier)
        .add(
          adopted,
          // Choosing the new server would carry a live session onto it unasked.
          activate: ref.read(connectionStateControllerProvider).isDown,
        ),
  );

  /// Null once the screen has been told there are none.
  ServerCredentials? _requireCredentials(Server server) {
    final credentials = server.credentials;
    if (credentials == null) {
      state = state.withProgress(
        const InstallFailed(
          clientOnlyPlan,
          InstallStep.checkAccess,
          ConfigFailure(ConfigFailureReason.missing),
        ),
      );
    }
    return credentials;
  }

  /// Puts a service container on a known server through the same pipeline.
  Future<void> installService(
    Server server,
    ServiceContainer service,
    Map<String, Object?> settings,
    InstallNotice notice,
  ) {
    final credentials = _requireCredentials(server);
    if (credentials == null) return Future<void>.value();
    return _run(
      job: InstallJob(
        target: ServiceInstall(service),
        hostName: server.hostName,
        route: AppRoutes.serviceInstalling,
      ),
      notice: notice,
      again: () => installService(server, service, settings, notice),
      hostName: server.hostName,
      credentials: credentials,
      start: (session) {
        final installer = ServiceInstaller(
          session,
          output: ref.read(installOutputProvider),
        );
        return (
          installer,
          installer.install(
            server: server,
            service: service,
            settings: settings,
          ),
        );
      },
      save: (updated) =>
          ref.read(serversControllerProvider.notifier).replace(updated),
    );
  }

  /// Containers this app already holds an access for. A peer carries no mark of
  /// who issued it, so this record is the only one.
  Set<DockerContainer> _issuedOn(String? serverId) {
    if (serverId == null) return const {};
    final server = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .where((entry) => entry.id == serverId)
        .firstOrNull;
    if (server == null) return const {};
    return {
      for (final entry in server.containers)
        if (clientIdOf(entry.protocolConfig) != null)
          if (DockerContainer.fromWireName(entry.containerName)
              case final DockerContainer container)
            container,
    };
  }

  Future<Result<void>> _store(SetupDraft draft, Server installed) {
    final servers = ref.read(serversControllerProvider.notifier);
    // Choosing the new server would carry a live session onto it unasked.
    final activate = ref.read(connectionStateControllerProvider).isDown;
    final id = draft.existingServerId;
    if (id == null) return servers.add(installed, activate: activate);

    final existing = _storedServer(ref, id);
    if (existing == null) return servers.add(installed, activate: activate);

    // The entry takes the credentials that now open the machine, with the key issued on the way in.
    final reached = installed.accessKey == null
        ? existing
        : existing.copyWith(
            credentials: installed.credentials,
            accessKey: installed.accessKey,
          );

    // Neither a spare entrance nor a live session changes the default door.
    final keepsDefault =
        draft.container == DockerContainer.awgAlt ||
        ref.read(connectionStateControllerProvider.notifier).isCarrying(id);
    return servers.replace(
      reached.withContainers(
        installed.containers,
        defaultContainerName:
            (keepsDefault ? existing.defaultContainerName : null) ??
            draft.container.wireName,
      ),
    );
  }

  /// Fills in the client half of a server that arrived without one.
  Future<void> completeServer(
    Server server,
    DockerContainer container,
    InstallNotice notice,
  ) {
    final credentials = _requireCredentials(server);
    if (credentials == null) return Future<void>.value();
    return _run(
      job: InstallJob(
        target: ProtocolInstall(container),
        hostName: server.hostName,
        route: '${AppRoutes.serverDetails}?id=${server.id}',
      ),
      notice: notice,
      again: () => completeServer(server, container, notice),
      hostName: server.hostName,
      credentials: credentials,
      start: (session) {
        final installer = ServerInstaller(
          session,
          output: ref.read(installOutputProvider),
        );
        return (installer, installer.completeServer(server, container));
      },
      save: (updated) =>
          ref.read(serversControllerProvider.notifier).replace(updated),
    );
  }

  /// Rewrites an installed XRay config and reissues the client half. Not the
  /// port: it belongs to `docker run`.
  Future<Result<void>> reconfigure(
    Server server,
    DockerContainer container,
    Map<String, Object?> settings,
  ) async {
    final credentials = server.credentials;
    if (credentials == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }

    SshSession? session;
    try {
      session = await openFreshSession(ref, server.hostName, credentials);
      await republishXrayIfNeeded(
        session: session,
        container: container,
        hostName: server.hostName,
        settings: settings,
      );
      final issued = await issueXrayClientConfig(
        session: session,
        container: container,
        hostName: server.hostName,
        serverConfig: containerConfigOf(container, settings),
        rewriteServerConfig: true,
      );
      ref.read(xrayDeadSiteControllerProvider.notifier).note(server.id, null);
      if (container == DockerContainer.xray) {
        ref
            .read(xrayOwnSiteControllerProvider.notifier)
            .note(server.id, await readXrayOwnSite(session, container));
      }
      return await ref
          .read(serversControllerProvider.notifier)
          .replace(
            server.withContainer(
              ContainerConfig(
                containerName: container.wireName,
                protocolConfig: issued,
              ),
            ),
          );
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    } finally {
      await session?.close();
    }
  }

  void cancel() => _installer?.cancel();

  Future<void> _run({
    required InstallJob job,
    required InstallNotice notice,
    required Future<void> Function() again,
    required String hostName,
    required ServerCredentials credentials,
    required (CancellableInstall, Stream<InstallProgress>) Function(SshSession)
    start,
    required Future<Result<void>> Function(Server) save,
  }) async {
    if (state.isRunning) return;
    if (_ending case final previous?) {
      await previous;
      if (state.isRunning || _ending != null) return;
    }
    final ending = Completer<void>();
    _ending = ending.future;
    try {
      await _attempt(
        job: job,
        notice: notice,
        again: again,
        hostName: hostName,
        credentials: credentials,
        start: start,
        save: save,
      );
    } finally {
      _ending = null;
      ending.complete();
    }
  }

  Future<void> _attempt({
    required InstallJob job,
    required InstallNotice notice,
    required Future<void> Function() again,
    required String hostName,
    required ServerCredentials credentials,
    required (CancellableInstall, Stream<InstallProgress>) Function(SshSession)
    start,
    required Future<Result<void>> Function(Server) save,
  }) async {
    _again = again;
    ref.read(installOutputProvider).startStep();
    state = InstallActivity(job: job, progress: const InstallPending());
    final foreground = ref.read(installForegroundProvider);
    var plan = fullInstallPlan;
    var step = InstallStep.checkAccess;

    try {
      final record = InstallRecord.of(job);
      if (record != null) await _records.write(record);
      // Before the first socket, so the hold keeps the process alive once the screen goes off.
      await foreground.show(
        title: notice.title,
        text: notice.running,
        step: 0,
        steps: 0,
      );
      final session = _session = await openFreshSession(
        ref,
        hostName,
        credentials,
      );
      final (installer, events) = start(session);
      _installer = installer;

      await for (final event in events) {
        if (event case InstallRunning(plan: final running, :final position)) {
          plan = running;
          step = event.step;
          await foreground.show(
            title: notice.title,
            text: notice.running,
            step: position,
            steps: running.length,
          );
        }
        if (event case InstallSucceeded(:final server)) {
          switch (await save(server)) {
            case Success():
              state = state.withProgress(event);
            case Failure(:final failure):
              state = state.withProgress(
                InstallFailed(plan, plan.last, failure),
              );
          }
          continue;
        }
        state = state.withProgress(event);
      }
    } on AppFailure catch (failure) {
      state = state.withProgress(
        InstallFailed(fullInstallPlan, InstallStep.checkAccess, failure),
      );
    } on Object catch (error, stackTrace) {
      // Left pending, it would refuse every later install.
      _logger.error('The installation broke off', error, stackTrace);
      state = state.withProgress(
        InstallFailed(
          plan,
          step,
          const PlatformFailure(PlatformFailureReason.unexpected),
        ),
      );
    } finally {
      await _release();
      await _records.clear();
      await switch (state.progress) {
        InstallFailed() => foreground.failed(
          title: notice.title,
          text: notice.failed,
        ),
        _ => foreground.stop(),
      };
    }
  }

  Future<void> _release() async {
    _installer?.cancel();
    _installer = null;
    final session = _session;
    _session = null;
    await session?.close();
  }
}

String? _string(Object? value) => value is String ? value : null;
