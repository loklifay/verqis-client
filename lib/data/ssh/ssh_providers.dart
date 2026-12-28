import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/server/server.dart';
import '../settings/cached_preference_reader.dart';
import '../settings/session_preferences.dart';
import 'dart_ssh_session.dart';
import 'host_checks.dart';
import 'known_hosts.dart';
import 'private_key.dart';
import 'script_registry.dart';
import 'ssh_session.dart';
import 'ssh_session_pool.dart';

part 'ssh_providers.g.dart';

/// A provider so tests can replace the one step no fake server stands in for.
typedef SshConnect = Future<SshSession> Function({
  required String hostName,
  required ServerCredentials credentials,
  HostKeyCheck? checkHostKey,
});

/// The preference is read as each connection opens, the jump host's included.
@Riverpod(keepAlive: true)
SshConnect sshConnect(Ref ref) {
  final preferences = CachedPreferenceReader(
    ref.watch(sharedPreferencesProvider),
  );
  return ({required hostName, required credentials, checkHostKey}) =>
      DartSshSession.connect(
        hostName: hostName,
        credentials: credentials,
        checkHostKey: checkHostKey,
        asOpenSsh: storedSshAsOpenSsh(preferences),
      );
}

/// Overridden with a zero idle where a test cannot leave a timer behind.
@Riverpod(keepAlive: true)
SshSessionPool sshSessionPool(Ref ref) {
  final pool = SshSessionPool();
  ref.onDispose(() => unawaited(pool.close()));
  return pool;
}

typedef SshChangePassword = Future<void> Function({
  required String hostName,
  required ServerCredentials credentials,
  required String newPassword,
  String? currentPassword,
  HostKeyCheck? checkHostKey,
});

@Riverpod(keepAlive: true)
SshChangePassword sshChangePassword(Ref ref) {
  final preferences = CachedPreferenceReader(
    ref.watch(sharedPreferencesProvider),
  );
  return ({
    required hostName,
    required credentials,
    required newPassword,
    currentPassword,
    checkHostKey,
  }) => DartSshSession.changeExpiredPassword(
    hostName: hostName,
    credentials: credentials,
    newPassword: newPassword,
    currentPassword: currentPassword,
    checkHostKey: checkHostKey,
    asOpenSsh: storedSshAsOpenSsh(preferences),
  );
}

/// Whose password expired: the server's own account or its jump host's.
enum PasswordHolder {
  server,
  jumpHost;

  static PasswordHolder? of(AppFailure failure) => switch (failure) {
    SshFailure(reason: SshFailureReason.passwordExpired) => server,
    SshFailure(reason: SshFailureReason.jumpPasswordExpired) => jumpHost,
    _ => null,
  };

  ({String hostName, ServerCredentials credentials}) account(
    String hostName,
    ServerCredentials credentials,
  ) => switch ((this, credentials.jumpHost)) {
    (jumpHost, final SshJumpHost jump) => (
      hostName: jump.hostName,
      credentials: jump.credentials,
    ),
    _ => (hostName: hostName, credentials: credentials),
  };
}

/// `passwd` asks an account other than root for its current password, which
/// the app holds only where the account signs in by password.
bool asksCurrentPassword(ServerCredentials account) =>
    isPrivateKey(account.secretData) && account.userName != 'root';

/// The credentials that open the machine now: with [newPassword] in place of
/// the expired one, or as they were where a key signs in.
Future<Result<ServerCredentials>> changeServerPassword({
  required SshChangePassword change,
  required KnownHostsRepository knownHosts,
  required String hostName,
  required ServerCredentials credentials,
  required String newPassword,
  String? currentPassword,
  PasswordHolder holder = PasswordHolder.server,
}) async {
  final account = holder.account(hostName, credentials);
  try {
    await change(
      hostName: account.hostName,
      credentials: account.credentials,
      newPassword: newPassword,
      currentPassword: currentPassword,
      checkHostKey: knownHosts,
    );
  } on AppFailure catch (failure) {
    return Result.failure(failure);
  }
  final renewed = isPrivateKey(account.credentials.secretData)
      ? account.credentials
      : account.credentials.copyWith(secretData: newPassword);
  return Result.success(switch ((holder, credentials.jumpHost)) {
    (PasswordHolder.jumpHost, final SshJumpHost jump) => credentials.copyWith(
      jumpHost: SshJumpHost(hostName: jump.hostName, credentials: renewed),
    ),
    _ => renewed,
  });
}

/// Runs `uname -a` where the credentials are typed, so «wrong password» appears
/// under its field, and answers what [inspect] reads off the machine. Takes no
/// `Ref`: one caller is a widget.
Future<Result<T>> verifyServerAccess<T>({
  required SshConnect connect,
  required HostKeyCheck checkHostKey,
  required String hostName,
  required ServerCredentials credentials,
  required Future<T> Function(SshSession session) inspect,
}) async {
  SshSession? session;
  try {
    session = await connect(
      hostName: hostName,
      credentials: credentials,
      checkHostKey: checkHostKey,
    );
    await checkConnection(session, const ScriptRegistry());
    return Result.success(await inspect(session));
  } on AppFailure catch (failure) {
    return Result.failure(failure);
  } finally {
    await session?.close();
  }
}
