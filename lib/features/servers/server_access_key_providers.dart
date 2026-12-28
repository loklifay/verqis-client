/// Issuing, revoking and inspecting the SSH key of an already stored server.
library;

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/install/ssh_password_auth.dart';
import '../../data/ssh/access_key.dart';
import '../../data/ssh/host_checks.dart';
import '../../data/ssh/script_registry.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/server/server.dart';
import 'servers_providers.dart';

part 'server_access_key_providers.g.dart';

const AppLogger _logger = AppLogger('access-key');

bool canIssueAccessKey(Server server) => server.credentials != null;

@riverpod
class ServerAccessKeyController extends _$ServerAccessKeyController {
  @override
  Future<void> build() async {}

  /// Also replaces a key: the new line is proved before the old one is removed.
  /// An old line that will not come off is logged and left as a stray.
  Future<Result<void>> issue(
    Server server, {
    required ServerCredentials credentials,
  }) async {
    return _run(server, credentials, (session) async {
      final key = await issueAndVerifyAccessKey(
        session: session,
        credentials: credentials,
        login: (attempt) => openFreshSession(ref, server.hostName, attempt),
      );
      if (server.accessKey case final previous?) {
        try {
          await removeAccessKey(session: session, publicLine: previous);
        } on AppFailure catch (failure, stackTrace) {
          _logger.failure(
            'The key it walked by before was left on the machine',
            failure,
            stackTrace,
          );
        }
      }
      return server.copyWith(
        credentials: credentials.copyWith(secretData: key.privateKeyPem),
        accessKey: key.publicLine,
      );
    });
  }

  /// [password] is proved by a login first: after the line is gone it is the
  /// only way in, so password sign-in is turned back on before it.
  Future<Result<void>> revoke(Server server, {required String password}) async {
    final credentials = server.credentials;
    final line = server.accessKey;
    if (credentials == null || line == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    final restored = credentials.copyWith(secretData: password);

    return _run(server, credentials, (session) async {
      await session.run(sshPasswordAuthOnCommand);
      final proof = await openFreshSession(ref, server.hostName, restored);
      try {
        await checkConnection(proof, const ScriptRegistry());
      } finally {
        await proof.close();
      }
      await removeAccessKey(session: session, publicLine: line);
      return server.copyWith(credentials: restored, clearAccessKey: true);
    });
  }

  /// A server restored from a backup older than the key has no mark, yet the
  /// line is still in `authorized_keys`.
  Future<Result<List<String>>> inspect(
    Server server, {
    required ServerCredentials credentials,
  }) async {
    final held = ref.keepAlive();
    state = const AsyncLoading();
    SshSession? session;
    try {
      session = await openFreshSession(ref, server.hostName, credentials);
      final lines = await readAccessKeyLines(session);
      state = const AsyncData(null);
      return Result.success(lines);
    } on AppFailure catch (failure) {
      state = const AsyncData(null);
      return Result.failure(failure);
    } finally {
      await session?.close();
      held.close();
    }
  }

  /// Keeps the line currently in use.
  Future<Result<void>> removeStray(
    Server server, {
    required ServerCredentials credentials,
    required List<String> lines,
  }) async {
    final stray = [
      for (final line in lines)
        if (line != server.accessKey) line,
    ];
    if (stray.isEmpty) return const Success<void>(null);

    return _run(server, credentials, (session) async {
      for (final line in stray) {
        await removeAccessKey(session: session, publicLine: line);
      }
      return null;
    });
  }

  /// Leaves the stored server alone, for a caller about to delete it. Password
  /// sign-in comes back first: the line may be the only way in.
  Future<Result<void>> revokeBeforeDeletion(Server server) async {
    final line = server.accessKey;
    final credentials = server.credentials;
    if (line == null || credentials == null) return const Success<void>(null);
    return _run(server, credentials, (session) async {
      await session.run(sshPasswordAuthOnCommand);
      await removeAccessKey(session: session, publicLine: line);
      return null;
    });
  }

  /// Stored before anything is called done: an unrecorded line is a way in
  /// nobody can name.
  Future<Result<void>> _run(
    Server server,
    ServerCredentials credentials,
    Future<Server?> Function(SshSession session) action,
  ) async {
    final held = ref.keepAlive();
    state = const AsyncLoading();
    SshSession? session;
    try {
      session = await openFreshSession(ref, server.hostName, credentials);
      final updated = await action(session);
      state = const AsyncData(null);
      if (updated == null) return const Success<void>(null);
      return await ref
          .read(serversControllerProvider.notifier)
          .replace(updated);
    } on AppFailure catch (failure) {
      state = const AsyncData(null);
      return Result.failure(failure);
    } finally {
      await session?.close();
      held.close();
    }
  }
}
