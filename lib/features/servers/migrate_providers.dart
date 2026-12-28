import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/platform_providers.dart';
import '../../core/result.dart';
import '../../data/install/server_mover.dart';
import '../../data/ssh/closed_keys.dart';
import '../../data/ssh/ssh_providers.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/server/server.dart';
import '../home/connection_providers.dart';
import 'servers_providers.dart';

part 'migrate_providers.g.dart';

const AppLogger _logger = AppLogger('migrate');

/// The same machine is a valid destination: it updates the images and keeps
/// the accesses. [passphrases] open the keys of [credentials].
typedef MigrationTarget = ({
  String hostName,
  ServerCredentials credentials,
  KeyPassphrases passphrases,
  bool sameMachine,
  bool retireSource,
});

typedef MoverOf = ServerMover Function({
  required SessionOpener openSource,
  required SessionOpener openTarget,
});

/// How a move installs.
@riverpod
MoverOf serverMover(Ref ref) => ServerMover.new;

/// Null while nothing is running. Keeps the last event afterwards.
@riverpod
class MigrateController extends _$MigrateController {
  ServerMover? _mover;

  @override
  MigrationProgress? build() => null;

  void clear() {
    if (state?.isRunning != true) state = null;
  }

  void cancel() => _mover?.cancel();

  /// [title], [stageText] and [failureText] are the notice the process is held
  /// alive by.
  Future<void> run(
    Server server,
    MigrationTarget target, {
    required String title,
    required String Function(MigrationStage stage) stageText,
    required String Function(AppFailure failure) failureText,
  }) async {
    if (state?.isRunning == true) return;
    final source = server.credentials;
    if (source == null) {
      state = const MigrationFailed(
        MigrationStage.reading,
        ConfigFailure(ConfigFailureReason.missing),
      );
      return;
    }

    final held = ref.keepAlive();
    // Before the first socket: a move killed halfway must not leave the record on a stopped machine.
    final foreground = ref.read(installForegroundProvider);
    await foreground.show(
      title: title,
      text: stageText(MigrationStage.reading),
      step: 0,
      steps: 0,
    );

    final connect = ref.read(sshConnectProvider);
    final knownHosts = await ref.read(knownHostsRepositoryProvider.future);
    var credentials = target.credentials;
    final mover = _mover = ref.read(serverMoverProvider)(
      openSource: () => connect(
        hostName: server.hostName,
        credentials: source,
        checkHostKey: knownHosts,
      ),
      openTarget: () => connect(
        hostName: target.hostName,
        credentials: credentials,
        checkHostKey: knownHosts,
      ),
    );

    final servers = ref.read(serversControllerProvider.notifier);
    // The record as stored now: what was edited during the move stays.
    Future<Result<void>> record(Server moved) async {
      final saved = await servers.edit(
        moved.id,
        (stored) =>
            stored.movedTo(hostName: target.hostName, credentials: credentials),
      );
      if (saved case Failure(:final failure)) {
        _logger.failure('The moved server was not written down', failure);
      }
      return saved;
    }

    final connection = ref.read(connectionStateControllerProvider.notifier);
    var resume = false;
    try {
      credentials = await openCredentials(credentials, target.passphrases);
      // The containers stop, and with them a tunnel this very SSH may ride.
      resume = switch (await connection.standDownFor(server.id)) {
        Success(:final value) => value,
        Failure(:final failure) => throw failure,
      };
      await for (final event in mover.move(
        server,
        hostName: target.hostName,
        credentials: credentials,
        sameMachine: target.sameMachine,
        record: record,
        retireSource: target.retireSource,
      )) {
        state = event;
        if (event case MigrationRunning(
          :final stage,
          :final done,
          :final total,
        )) {
          await foreground.show(
            title: title,
            text: stageText(stage),
            step: done,
            steps: total,
          );
        }
      }
    } on AppFailure catch (failure, stackTrace) {
      _logger.failure('The move did not finish', failure, stackTrace);
      state = MigrationFailed(MigrationStage.reading, failure);
    } finally {
      _mover = null;
      // The notice is left behind on failure on purpose.
      if (state case MigrationFailed(:final failure)) {
        await foreground.failed(title: title, text: failureText(failure));
      } else {
        await foreground.stop();
      }
      if (resume) await connection.connect();
      held.close();
    }
  }
}
