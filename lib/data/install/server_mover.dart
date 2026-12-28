/// Moving a server, including onto the same machine to rebuild its images.
/// Everything is read before anything is installed, and the old machine is
/// only ever stopped, never cleared.
library;

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_migration.dart';
import '../../domain/service/service_container.dart';
import '../config/connection_endpoint.dart';
import '../config/protocol_codec.dart';
import '../ssh/host_checks.dart';
import '../ssh/script_registry.dart';
import '../ssh/script_vars.dart';
import '../ssh/ssh_session.dart';
import 'dns_configurator.dart';
import 'install_step.dart';
import 'rebuild_guard.dart';
import 'server_installer.dart';
import 'server_migration.dart';
import 'service_installer.dart';

const AppLogger _logger = AppLogger('migration');

enum MigrationStage {
  reading,
  installing,
  restoring,
  checking,
  rollingBack,
  retiring,
}

sealed class MigrationProgress {
  const MigrationProgress();

  bool get isRunning => this is MigrationRunning;
}

final class MigrationRunning extends MigrationProgress {
  const MigrationRunning(
    this.stage, {
    this.containerName,
    this.done = 0,
    this.total = 0,
  });

  final MigrationStage stage;

  /// Null where the stage is about the whole server.
  final String? containerName;

  final int done;
  final int total;
}

final class MigrationSucceeded extends MigrationProgress {
  const MigrationSucceeded(
    this.server, {
    required this.sourceRetired,
    required this.sameMachine,
  });

  final Server server;

  final bool sameMachine;

  /// False when not asked for or when stopping failed.
  final bool sourceRetired;
}

final class MigrationFailed extends MigrationProgress {
  const MigrationFailed(
    this.stage,
    this.failure, {
    this.sourceIsWhole = true,
    this.notRolledBack,
  });

  final MigrationStage stage;
  final AppFailure failure;

  /// True for every failure before the first install.
  final bool sourceIsWhole;

  /// A rebuild that had touched something: the containers it could not put
  /// back, empty when every one is back. Null where nothing was rolled back.
  final List<String>? notRolledBack;
}

/// Stopped when asked, before anything that cannot be taken back.
final class MigrationCancelled extends MigrationProgress {
  const MigrationCancelled({required this.sourceIsWhole, this.notRolledBack});

  /// As [MigrationFailed.sourceIsWhole].
  final bool sourceIsWhole;

  /// As [MigrationFailed.notRolledBack].
  final List<String>? notRolledBack;
}

/// Writes the moved server down. The old machine is stopped only once it
/// succeeded.
typedef RecordMove = Future<Result<void>> Function(Server moved);

/// An opener rather than a session: the destination is reached only after the
/// source has been read.
typedef SessionOpener = Future<SshSession> Function();

typedef InstallContainer = Stream<InstallProgress> Function(
  SshSession session,
  DockerContainer container,
  ContainerConfig config, {
  required String hostName,
  required ServerCredentials credentials,
  required bool inPlace,
});

typedef ClearContainer = Future<void> Function(
  SshSession session,
  DockerContainer container, {
  required String hostName,
});

typedef InstallService = Stream<InstallProgress> Function(
  SshSession session,
  Server server,
  ServiceContainer service,
  ContainerConfig config,
);

final class ServerMover implements CancellableInstall {
  ServerMover({
    required this.openSource,
    required this.openTarget,
    this.installContainer = _defaultInstallContainer,
    this.clearContainer = _defaultClearContainer,
    this.installService = _defaultInstallService,
    RebuildGuard? guard,
  }) : guard = guard ?? DockerRebuildGuard();

  final SessionOpener openSource;
  final SessionOpener openTarget;

  final InstallContainer installContainer;
  final ClearContainer clearContainer;
  final InstallService installService;
  final RebuildGuard guard;

  bool _isCancelled = false;

  @override
  void cancel() => _isCancelled = true;

  /// [credentials] are the destination's. [sameMachine] is what was chosen,
  /// not read from the address, as two addresses may name one machine.
  /// [retireSource] is ignored for a move onto the same machine.
  Stream<MigrationProgress> move(
    Server server, {
    required String hostName,
    required ServerCredentials credentials,
    required bool sameMachine,
    required RecordMove record,
    bool retireSource = true,
  }) async* {
    final paths = migratedPathsOf(server);

    SshSession? source;
    SshSession? target;
    var stage = MigrationStage.reading;
    // On the same machine: the containers set aside so far, in order.
    final kept = <String>[];
    var snapshot = ServerSnapshot.empty;
    try {
      yield MigrationRunning(stage, total: paths.length);
      source = await openSource();
      if (sameMachine) {
        for (final container in server.containers) {
          await guard.recover(source, container.containerName);
        }
      }
      if (paths.containsKey(AmneziaDns.containerName)) {
        await adoptEarlierDnsLayout(source);
      }
      switch (await captureServer(source, paths)) {
        case Failure(:final failure):
          yield MigrationFailed(stage, failure);
          return;
        case Success(:final value):
          snapshot = value;
      }
      if (_isCancelled) {
        yield const MigrationCancelled(sourceIsWhole: true);
        return;
      }

      final destination = sameMachine ? source : await openTarget();
      target = destination;
      if (!sameMachine && await _oneDocker(source, destination, server)) {
        yield MigrationFailed(
          stage,
          const ServerFailure(ServerFailureReason.sameMachine),
        );
        return;
      }

      var moved = server;
      final containers = server.tunnelContainers;
      final services = server.serviceContainers;
      final total = containers.length + services.length;
      var done = 0;
      stage = MigrationStage.installing;

      Future<AppFailure?> setAside(String name) async {
        if (!sameMachine) return null;
        // Ahead of the answer: a command whose answer is lost still ran.
        kept.add(name);
        if (await guard.keep(destination, name)) return null;
        kept.remove(name);
        return const ServerFailure(ServerFailureReason.rebuildImageNotKept);
      }

      for (final container in containers) {
        final kind = DockerContainer.fromWireName(container.containerName);
        if (kind == null) continue;
        yield MigrationRunning(
          MigrationStage.installing,
          containerName: container.containerName,
          done: done,
          total: total,
        );
        if (await setAside(container.containerName) case final failure?) {
          yield* _failed(stage, failure, destination, kept, snapshot, paths);
          return;
        }
        // Otherwise the installer finds the container and only issues a config.
        await clearContainer(destination, kind, hostName: hostName);
        final installed = await _drain(
          installContainer(
            destination,
            kind,
            container,
            hostName: hostName,
            credentials: credentials,
            inPlace: sameMachine,
          ),
        );
        if (installed case Failure(:final failure)) {
          yield* _failed(stage, failure, destination, kept, snapshot, paths);
          return;
        }
        done++;
        if (_isCancelled) {
          yield* _cancelled(destination, kept, snapshot, paths);
          return;
        }
      }

      for (final service in services) {
        final kind = ServiceContainer.fromWireName(service.containerName);
        if (kind == null) continue;
        yield MigrationRunning(
          MigrationStage.installing,
          containerName: service.containerName,
          done: done,
          total: total,
        );
        if (await setAside(service.containerName) case final failure?) {
          yield* _failed(stage, failure, destination, kept, snapshot, paths);
          return;
        }
        final installed = await _drain(
          installService(
            destination,
            moved.movedTo(hostName: hostName, credentials: credentials),
            kind,
            service,
          ),
        );
        if (installed case Failure(:final failure)) {
          yield* _failed(stage, failure, destination, kept, snapshot, paths);
          return;
        }
        done++;
        if (_isCancelled) {
          yield* _cancelled(destination, kept, snapshot, paths);
          return;
        }
      }

      done = 0;
      stage = MigrationStage.restoring;
      for (final archive in snapshot.containers) {
        yield MigrationRunning(
          MigrationStage.restoring,
          containerName: archive.containerName,
          done: done,
          total: snapshot.containers.length,
        );
        final into = paths[archive.containerName];
        if (into == null) continue;
        final restored = await restoreContainer(
          destination,
          archive,
          into: into,
        );
        if (restored case Failure(:final failure)) {
          yield* _failed(stage, failure, destination, kept, snapshot, paths);
          return;
        }
        done++;
        if (_isCancelled) {
          yield* _cancelled(destination, kept, snapshot, paths);
          return;
        }
      }

      if (_isCancelled) {
        yield* _cancelled(destination, kept, snapshot, paths);
        return;
      }
      if (sameMachine) {
        stage = MigrationStage.checking;
        for (final (index, name) in kept.indexed) {
          yield MigrationRunning(
            stage,
            containerName: name,
            done: index,
            total: kept.length,
          );
          if (!await guard.ready(destination, name)) {
            yield* _failed(
              stage,
              const ServerFailure(ServerFailureReason.rebuildNotReady),
              destination,
              kept,
              snapshot,
              paths,
            );
            return;
          }
        }
        if (!await _settle(destination, kept)) {
          yield* _failed(
            stage,
            const ServerFailure(ServerFailureReason.dockerFailed),
            destination,
            kept,
            snapshot,
            paths,
          );
          return;
        }
        await _release(destination, kept);
      }

      // On another machine the record must point at it before the old one stops.
      if (!sameMachine) {
        moved = moved.movedTo(hostName: hostName, credentials: credentials);
        if (await record(moved) case Failure(:final failure)) {
          yield MigrationFailed(stage, failure, sourceIsWhole: false);
          return;
        }
      }

      var retired = false;
      if (retireSource && !sameMachine) {
        stage = MigrationStage.retiring;
        yield MigrationRunning(stage);
        final stopped = await retireServer(source, [
          for (final container in server.containers) container.containerName,
        ]);
        retired = stopped is Success<void>;
      }

      yield MigrationSucceeded(
        moved,
        sourceRetired: retired,
        sameMachine: sameMachine,
      );
    } on AppFailure catch (failure) {
      if (target case final SshSession destination when kept.isNotEmpty) {
        yield* _failed(stage, failure, destination, kept, snapshot, paths);
      } else {
        yield MigrationFailed(
          stage,
          failure,
          sourceIsWhole: stage == MigrationStage.reading,
        );
      }
    } finally {
      await source?.close();
      if (target != null && !identical(target, source)) await target.close();
    }
  }

  /// [containerName] built again on its machine to listen on [port], with
  /// its accesses. The archive, taken on the old port, is rewritten before the
  /// new container is checked. The server it ends with is not written down.
  Stream<MigrationProgress> movePort(
    Server server, {
    required String containerName,
    required int port,
  }) async* {
    final container = server.tunnelContainerNamed(containerName);
    final kind = container?.container;
    final from = container == null ? null : stockPortOf(container);
    final credentials = server.credentials;
    if (container == null ||
        kind == null ||
        from == null ||
        credentials == null) {
      yield const MigrationFailed(
        MigrationStage.reading,
        ConfigFailure(ConfigFailureReason.missing),
      );
      return;
    }
    final into = migratedPathOfContainer(kind);
    final paths = {containerName: into};
    final kept = <String>[];
    var snapshot = ServerSnapshot.empty;
    var stage = MigrationStage.reading;
    SshSession? session;
    try {
      yield MigrationRunning(stage, total: 1);
      final machine = session = await openSource();
      await guard.recover(machine, containerName);
      await checkPortIsFree(
        machine,
        port: '$port',
        transportProto: kind.protocol == VpnProtocol.xray ? 'tcp' : 'udp',
      );
      switch (await captureServer(machine, paths)) {
        case Failure(:final failure):
          yield MigrationFailed(stage, failure);
          return;
        case Success(:final value):
          snapshot = value;
      }
      if (_isCancelled) {
        yield const MigrationCancelled(sourceIsWhole: true);
        return;
      }

      stage = MigrationStage.installing;
      yield MigrationRunning(stage, containerName: containerName, total: 1);
      kept.add(containerName);
      if (!await guard.keep(machine, containerName)) {
        yield MigrationFailed(
          stage,
          const ServerFailure(ServerFailureReason.rebuildImageNotKept),
        );
        return;
      }
      final moved = withEntrancePort(container, port);
      await clearContainer(machine, kind, hostName: server.hostName);
      final installed = await _drain(
        installContainer(
          machine,
          kind,
          moved,
          hostName: server.hostName,
          credentials: credentials,
          inPlace: true,
        ),
      );
      if (installed case Failure(:final failure)) {
        yield* _failed(stage, failure, machine, kept, snapshot, paths);
        return;
      }
      if (_isCancelled) {
        yield* _cancelled(machine, kept, snapshot, paths);
        return;
      }

      stage = MigrationStage.restoring;
      yield MigrationRunning(stage, containerName: containerName, total: 1);
      for (final archive in snapshot.containers) {
        final restored = await restoreContainer(machine, archive, into: into);
        if (restored case Failure(:final failure)) {
          yield* _failed(stage, failure, machine, kept, snapshot, paths);
          return;
        }
      }
      final rewritten = await movePortInContainer(
        machine,
        kind,
        from: from,
        to: port,
      );
      if (rewritten case Failure(:final failure)) {
        yield* _failed(stage, failure, machine, kept, snapshot, paths);
        return;
      }

      stage = MigrationStage.checking;
      yield MigrationRunning(stage, containerName: containerName, total: 1);
      if (!await guard.ready(machine, containerName)) {
        yield* _failed(
          stage,
          const ServerFailure(ServerFailureReason.rebuildNotReady),
          machine,
          kept,
          snapshot,
          paths,
        );
        return;
      }
      if (!await _settle(machine, kept)) {
        yield* _failed(
          stage,
          const ServerFailure(ServerFailureReason.dockerFailed),
          machine,
          kept,
          snapshot,
          paths,
        );
        return;
      }
      await _release(machine, kept);

      yield MigrationSucceeded(
        server.withContainer(moved),
        sourceRetired: false,
        sameMachine: true,
      );
    } on AppFailure catch (failure) {
      if (session case final SshSession machine when kept.isNotEmpty) {
        yield* _failed(stage, failure, machine, kept, snapshot, paths);
      } else {
        yield MigrationFailed(stage, failure);
      }
    } finally {
      await session?.close();
    }
  }

  /// Asked again when an answer is lost: the next rebuild undoes a finished one
  /// left unmarked.
  Future<bool> _settle(SshSession target, List<String> kept) async {
    for (final name in kept) {
      bool settled;
      try {
        settled = await guard.settle(target, name);
      } on AppFailure catch (failure) {
        _logger.failure('A rebuild was not marked finished', failure);
        settled = await guard.settle(target, name);
      }
      if (!settled) return false;
    }
    return true;
  }

  /// The new containers already serve, so a failure here is only logged.
  Future<void> _release(SshSession target, List<String> kept) async {
    for (final name in kept) {
      try {
        await guard.release(target, name);
      } on AppFailure catch (failure) {
        _logger.failure('A replaced container was not removed', failure);
      }
    }
  }

  /// On the same machine every container set aside goes back, newest first,
  /// with its accesses from the copy read before anything was touched.
  Stream<MigrationProgress> _failed(
    MigrationStage stage,
    AppFailure failure,
    SshSession target,
    List<String> kept,
    ServerSnapshot snapshot,
    Map<String, String> paths,
  ) async* {
    if (kept.isEmpty) {
      yield MigrationFailed(
        stage,
        failure,
        sourceIsWhole:
            failure ==
            const ServerFailure(ServerFailureReason.rebuildImageNotKept),
      );
      return;
    }
    yield const MigrationRunning(MigrationStage.rollingBack);
    final left = await _rollBack(target, kept, snapshot, paths);
    yield MigrationFailed(
      stage,
      failure,
      sourceIsWhole: left.isEmpty,
      notRolledBack: left,
    );
  }

  /// A stop between containers puts back what it touched: a half-rebuilt
  /// server would answer its clients with keys they do not have. Another
  /// machine is left as far as it got, the old one untouched.
  Stream<MigrationProgress> _cancelled(
    SshSession target,
    List<String> kept,
    ServerSnapshot snapshot,
    Map<String, String> paths,
  ) async* {
    if (kept.isEmpty) {
      yield const MigrationCancelled(sourceIsWhole: false);
      return;
    }
    yield const MigrationRunning(MigrationStage.rollingBack);
    final left = await _rollBack(target, kept, snapshot, paths);
    yield MigrationCancelled(sourceIsWhole: left.isEmpty, notRolledBack: left);
  }

  /// Whether both sessions reached one Docker: a container of the server
  /// has the same id on both sides, which no two machines share.
  Future<bool> _oneDocker(
    SshSession source,
    SshSession target,
    Server server,
  ) async {
    for (final container in server.containers) {
      final command =
          "sudo -n docker inspect --format '{{.Id}}' "
          "'${container.containerName}'";
      final here = (await source.run(command)).stdout.trim();
      if (here.isEmpty) continue;
      if ((await target.run(command)).stdout.trim() == here) return true;
    }
    return false;
  }

  Future<List<String>> _rollBack(
    SshSession target,
    List<String> kept,
    ServerSnapshot snapshot,
    Map<String, String> paths,
  ) async {
    final left = <String>[];
    for (final name in kept.reversed) {
      try {
        if (!await _putBack(target, name, snapshot, paths)) left.add(name);
      } on AppFailure catch (failure) {
        _logger.failure('A container was not put back', failure);
        left.add(name);
      }
    }
    return left;
  }

  Future<bool> _putBack(
    SshSession target,
    String name,
    ServerSnapshot snapshot,
    Map<String, String> paths,
  ) async {
    switch (await guard.giveBack(target, name)) {
      case GiveBack.failed:
        return false;
      case GiveBack.neverAside:
        return true;
      case GiveBack.returned:
        break;
    }
    final into = paths[name];
    final archive = snapshot.containers
        .where((archive) => archive.containerName == name)
        .firstOrNull;
    // A data volume the new container shared may hold what it wrote.
    if (into == null || archive == null) return true;
    return await restoreContainer(target, archive, into: into) is Success;
  }

  Future<Result<void>> _drain(Stream<InstallProgress> events) async {
    await for (final event in events) {
      if (event case InstallFailed(:final failure)) {
        return Result.failure(failure);
      }
    }
    return const Success(null);
  }
}

/// `alreadyIssued`: the archive brings the existing peer back.
Stream<InstallProgress> _defaultInstallContainer(
  SshSession session,
  DockerContainer container,
  ContainerConfig config, {
  required String hostName,
  required ServerCredentials credentials,
  required bool inPlace,
}) => ServerInstaller(session).installServer(
  hostName: hostName,
  credentials: credentials,
  container: container,
  serverConfig: config.protocolConfig,
  requestedPatches: config.patches.keys.toSet(),
  patchSettings: config.patches,
  alreadyIssued: {container},
  keepDataVolume: inPlace,
);

Future<void> _defaultClearContainer(
  SshSession session,
  DockerContainer container, {
  required String hostName,
}) async {
  await session.runScript(
    replaceVars(
      await const ScriptRegistry().shared(SharedScript.removeContainer),
      baseVarsFor(hostName: hostName, containerName: container.wireName),
    ),
  );
}

Stream<InstallProgress> _defaultInstallService(
  SshSession session,
  Server server,
  ServiceContainer service,
  ContainerConfig config,
) => ServiceInstaller(
  session,
).install(server: server, service: service, settings: config.serviceSettings);

/// Keyed by docker name. Unknown containers are left out.
Map<String, String> migratedPathsOf(Server server) {
  final paths = <String, String>{};
  for (final container in server.containers) {
    final name = container.containerName;
    if (DockerContainer.fromWireName(name) case final kind?) {
      paths[name] = migratedPathOfContainer(kind);
      continue;
    }
    if (ServiceContainer.fromWireName(name) case final service?) {
      if (migratedPathOfService(service) case final path?) paths[name] = path;
    }
  }
  return paths;
}
