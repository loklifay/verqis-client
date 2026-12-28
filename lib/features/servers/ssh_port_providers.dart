/// Moving the SSH port: the new way in is proved over its own session before
/// the old one is let go.
library;

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/install/ssh_port.dart';
import '../../data/ssh/host_checks.dart';
import '../../data/ssh/script_registry.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/server/server.dart';
import 'servers_providers.dart';

part 'ssh_port_providers.g.dart';

const AppLogger _logger = AppLogger('ssh-port');

enum SshPortOutcome { moved, reverted }

@riverpod
class SshPortController extends _$SshPortController {
  @override
  Future<void> build() async {}

  /// The new port is proved from its own session: a cloud security group can
  /// filter it.
  Future<Result<SshPortOutcome>> move(
    Server server, {
    required int port,
  }) async {
    final credentials = server.credentials;
    if (credentials == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }

    final held = ref.keepAlive();
    state = const AsyncLoading();
    SshSession? session;
    try {
      session = await openFreshSession(ref, server.hostName, credentials);
      final probe = await probeSshPort(session);
      if (probe.declared) {
        throw const ServerFailure(ServerFailureReason.sshConfigDeclared);
      }

      if (port != credentials.port) {
        await checkPortIsFree(session, port: '$port', transportProto: 'tcp');
      }

      await armSshPortGuard(session, probe: probe, port: credentials.port);
      await session.run(sshPortCommand(port: port, probe: probe));

      final moved = credentials.copyWith(port: port);
      if (await _answers(server, moved)) {
        await standDownSshPortGuard(session);
        state = const AsyncData(null);
        final saved = await ref
            .read(serversControllerProvider.notifier)
            .replace(server.copyWith(credentials: moved));
        return switch (saved) {
          Failure(:final failure) => Result.failure(failure),
          Success() => const Success(SshPortOutcome.moved),
        };
      }

      // Over the session still open on the old port, the only way back.
      _logger.warning('The new SSH port did not answer; putting it back');
      await session.run(
        sshPortRevertCommand(probe: probe, port: credentials.port),
      );
      // A timer left standing only puts back what is back already.
      try {
        await standDownSshPortGuard(session);
      } on AppFailure catch (failure) {
        _logger.failure('The SSH port guard did not stand down', failure);
      }
      state = const AsyncData(null);
      return const Success(SshPortOutcome.reverted);
    } on AppFailure catch (failure) {
      state = const AsyncData(null);
      return Result.failure(failure);
    } finally {
      await session?.close();
      held.close();
    }
  }

  /// A login and a command: mid-restart, an accepting socket proves nothing.
  Future<bool> _answers(Server server, ServerCredentials credentials) async {
    SshSession? proof;
    try {
      proof = await openFreshSession(ref, server.hostName, credentials);
      await checkConnection(proof, const ScriptRegistry());
      return true;
    } on AppFailure catch (failure) {
      _logger.failure('The machine did not answer on the new port', failure);
      return false;
    } finally {
      await proof?.close();
    }
  }
}
