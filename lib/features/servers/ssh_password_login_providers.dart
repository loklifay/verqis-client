/// Turning password sign-in to sshd off and on. Offered only where the app
/// itself signs in by key, or it would lock itself out.
library;

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/install/ssh_password_auth.dart';
import '../../data/ssh/private_key.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/server/server.dart';
import 'servers_providers.dart';

part 'ssh_password_login_providers.g.dart';

enum SshPasswordLogin {
  on,
  off,

  /// The app signs in by password: a key comes first.
  needsKey,

  /// No systemd to stand the guard, or a declared `sshd_config` (NixOS).
  unsupported,
}

/// Asked of the machine each time: sshd's own configuration is the truth, and
/// an edit made there by hand never disagrees with a flag kept here.
@riverpod
Future<SshPasswordLogin> sshPasswordLogin(Ref ref, String serverId) async {
  final server = ref
      .watch(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId);
  final credentials = server?.credentials;
  if (server == null || credentials == null) return SshPasswordLogin.needsKey;
  if (!isPrivateKey(credentials.secretData)) return SshPasswordLogin.needsKey;

  final session = await openFreshSession(ref, server.hostName, credentials);
  try {
    final probe = await probeSshPasswordAuth(session);
    if (!probe.systemd || probe.declared) return SshPasswordLogin.unsupported;
    return probe.passwordLogin ? SshPasswordLogin.on : SshPasswordLogin.off;
  } finally {
    await session.close();
  }
}

@riverpod
class SshPasswordLoginController extends _$SshPasswordLoginController {
  @override
  Future<void> build() async {}

  /// On needs no proof: it only adds a way in.
  Future<Result<void>> set(Server server, {required bool enabled}) async {
    final credentials = server.credentials;
    if (credentials == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    final held = ref.keepAlive();
    state = const AsyncLoading();
    SshSession? session;
    try {
      session = await openFreshSession(ref, server.hostName, credentials);
      if (enabled) {
        await session.run(sshPasswordAuthOnCommand);
      } else {
        await turnPasswordLoginOff(
          session: session,
          login: () => openFreshSession(ref, server.hostName, credentials),
        );
      }
      return const Success<void>(null);
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    } finally {
      await session?.close();
      state = const AsyncData(null);
      ref.invalidate(sshPasswordLoginProvider(server.id));
      held.close();
    }
  }
}
