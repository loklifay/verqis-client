import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../domain/server/server.dart';
import '../install/second_entrance.dart';
import '../storage/storage_providers.dart';
import 'ssh_providers.dart';
import 'ssh_session.dart';

/// Checks the host key against the one remembered on first contact. The
/// connection is shared with whoever else works on the same machine and
/// outlives [action] for a while.
Future<T> withServerSession<T>(
  Ref ref,
  Server server,
  Future<T> Function(SshSession session) action,
) async {
  final credentials = server.credentials;
  if (credentials == null) {
    throw const ConfigFailure(ConfigFailureReason.missing);
  }
  // The pool may log in seconds later, for another holder too, with [ref] gone.
  final container = ref.container;
  final session = await ref.read(sshSessionPoolProvider).lease((
    server.hostName,
    credentials,
  ), () => _openServerSession(container, server));
  try {
    return await action(session);
  } finally {
    await session.close();
  }
}

/// Holds the provider behind [ref] until [work] ends: one nobody listens to
/// is disposed at the next `await`, which stops a write halfway.
Future<T> keepingAlive<T>(Ref ref, Future<T> Function() work) async {
  final held = ref.keepAlive();
  try {
    return await work();
  } finally {
    held.close();
  }
}

/// A connection of its own, for a caller that closes it itself: one that
/// restarts what the connection rides on, or holds it for long.
Future<SshSession> openServerSession(Ref ref, Server server) =>
    _openServerSession(ref.container, server);

Future<SshSession> _openServerSession(
  ProviderContainer container,
  Server server,
) async {
  final credentials = server.credentials;
  if (credentials == null) {
    throw const ConfigFailure(ConfigFailureReason.missing);
  }

  final session = await _login(container, server.hostName, credentials);
  var adopted = false;
  try {
    await adoptSecondEntranceName(session, server);
    adopted = true;
  } finally {
    if (!adopted) await session.close();
  }
  return session;
}

/// A login of its own past the pool, where a session already open would prove
/// neither the port nor the credentials. The host key is checked as for any
/// other, and the caller closes it.
Future<SshSession> openFreshSession(
  Ref ref,
  String hostName,
  ServerCredentials credentials,
) => _login(ref.container, hostName, credentials);

Future<SshSession> _login(
  ProviderContainer container,
  String hostName,
  ServerCredentials credentials,
) async => container.read(sshConnectProvider)(
  hostName: hostName,
  credentials: credentials,
  checkHostKey: await container.read(knownHostsRepositoryProvider.future),
);
