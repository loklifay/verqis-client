import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/connection_endpoint.dart';
import '../../data/install/clients_table.dart';
import '../../data/install/host_ports.dart';
import '../../data/install/server_mover.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/ssh/server_session.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../home/connection_providers.dart';
import 'migrate_providers.dart';
import 'servers_providers.dart';

part 'entrance_port_providers.g.dart';

const AppLogger _logger = AppLogger('entrance-port');

/// What the machine says before anything moves: who holds the port, if
/// anyone, and how many accesses issued from the entrance keep the old one.
typedef EntrancePortCheck = ({String? holder, int issued});

/// Null while nothing ran. Keeps the last event afterwards, for the container
/// it names.
@riverpod
class EntrancePortController extends _$EntrancePortController {
  ServerMover? _mover;

  @override
  ({String containerName, MigrationProgress progress})? build() => null;

  void cancel() => _mover?.cancel();

  Future<EntrancePortCheck> check(
    Server server,
    ContainerConfig container,
    int port,
  ) async {
    final docker = container.container;
    if (docker == null) throw const ConfigFailure(ConfigFailureReason.missing);
    return withServerSession(ref, server, (session) async {
      final busy = await busyPortsOn(
        session,
        transport: docker.protocol == VpnProtocol.xray ? 'tcp' : 'udp',
      );
      final own = clientIdOf(container.protocolConfig);
      final clients = await readClients(
        session: session,
        container: docker,
        now: DateTime.now(),
      );
      return (
        holder: busy[port],
        issued: clients.where((client) => client.clientId != own).length,
      );
    });
  }

  /// [title], [stageText] and [failureText] are the notice the process is held
  /// alive by: the image is built on the machine, which takes minutes.
  Future<void> run(
    Server server,
    String containerName,
    int port, {
    required String title,
    required String Function(MigrationStage stage) stageText,
    required String Function(AppFailure failure) failureText,
  }) async {
    if (state?.progress.isRunning ?? false) return;
    final held = ref.keepAlive();
    final foreground = ref.read(installForegroundProvider);
    await foreground.show(
      title: title,
      text: stageText(MigrationStage.reading),
      step: 0,
      steps: 0,
    );
    final servers = ref.read(serversControllerProvider.notifier);
    final mover = _mover = ref.read(serverMoverProvider)(
      openSource: () => openServerSession(ref, server),
      openTarget: () => openServerSession(ref, server),
    );

    final connection = ref.read(connectionStateControllerProvider.notifier);
    var resume = false;
    try {
      // The container stops, and with it a tunnel this very SSH may ride.
      resume = switch (await connection.standDownFor(server.id)) {
        Success(:final value) => value,
        Failure(:final failure) => throw failure,
      };
      await for (final event in mover.movePort(
        server,
        containerName: containerName,
        port: port,
      )) {
        if (event is MigrationSucceeded) {
          // The record as stored now: what was edited meanwhile stays.
          final saved = await servers.edit(
            server.id,
            (stored) => switch (stored.tunnelContainerNamed(containerName)) {
              final container? => stored.withContainer(
                withEntrancePort(container, port),
              ),
              null => stored,
            },
          );
          if (saved case Failure(:final failure)) {
            _logger.failure('The new port was not written down', failure);
            state = (
              containerName: containerName,
              progress: MigrationFailed(
                MigrationStage.checking,
                failure,
                sourceIsWhole: false,
              ),
            );
            continue;
          }
        }
        state = (containerName: containerName, progress: event);
        if (event case MigrationRunning(:final stage)) {
          await foreground.show(
            title: title,
            text: stageText(stage),
            step: 0,
            steps: 0,
          );
        }
      }
    } on AppFailure catch (failure, stackTrace) {
      _logger.failure('The port did not move', failure, stackTrace);
      state = (
        containerName: containerName,
        progress: MigrationFailed(MigrationStage.reading, failure),
      );
    } finally {
      _mover = null;
      if (state?.progress case MigrationFailed(:final failure)) {
        await foreground.failed(title: title, text: failureText(failure));
      } else {
        await foreground.stop();
      }
      if (resume) await connection.connect();
      held.close();
    }
  }
}
