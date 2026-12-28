import 'dart:async';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import 'container_runtime.dart';
import 'ssh_session.dart';

const AppLogger _logger = AppLogger('ssh');

/// Keeps a connection open for [idle] after its last user, so the next action
/// on the same machine skips the handshake, the sign-in and the host probe.
/// Users share it: every command is a channel of its own.
final class SshSessionPool {
  SshSessionPool({
    this.idle = const Duration(seconds: 30),
    this.probe = const Duration(seconds: 5),
  });

  /// Zero closes a connection as soon as nobody holds it.
  final Duration idle;

  /// How long a connection left idle has to answer before a new one replaces it.
  final Duration probe;

  final Map<Object, _Pooled> _pooled = {};

  /// [key] names the machine and the way in: other credentials are another
  /// connection. The holder closes the lease, not the connection.
  Future<SshSession> lease(
    Object key,
    Future<SshSession> Function() open,
  ) async {
    final pooled = switch (_pooled[key]) {
      final _Pooled found when !found.broken => found,
      _ => _pooled[key] = _Pooled(key, open()),
    };
    pooled.users++;
    if (pooled.expiry case final Timer expiry) {
      expiry.cancel();
      pooled.expiry = null;
      pooled.session = _revived(pooled.session, open);
    }
    try {
      return _Lease(this, pooled, await pooled.session);
    } on Object {
      pooled.broken = true;
      await _release(pooled);
      rethrow;
    }
  }

  Future<SshSession> _revived(
    Future<SshSession> session,
    Future<SshSession> Function() open,
  ) async {
    final idle = await session;
    if (await idle.answers(within: probe)) return idle;
    unawaited(_closeQuietly(idle));
    return open();
  }

  Future<void> _release(_Pooled pooled) async {
    pooled.users--;
    if (pooled.users > 0) return;
    if (pooled.broken || idle == Duration.zero) return _drop(pooled);
    pooled.expiry = Timer(idle, () => unawaited(_drop(pooled)));
  }

  Future<void> _drop(_Pooled pooled) {
    pooled.expiry?.cancel();
    pooled.expiry = null;
    if (identical(_pooled[pooled.key], pooled)) _pooled.remove(pooled.key);
    return _closeOpened(pooled);
  }

  /// Also the connections still held: nothing outlives the pool.
  Future<void> close() async {
    final all = [..._pooled.values];
    _pooled.clear();
    for (final pooled in all) {
      pooled.expiry?.cancel();
    }
    await Future.wait(all.map(_closeOpened));
  }

  /// A connection that never opened has nothing to close, and its failure
  /// already went to everybody who waited for it.
  static Future<void> _closeOpened(_Pooled pooled) =>
      pooled.session.then(_closeQuietly, onError: (Object _) {});

  static Future<void> _closeQuietly(SshSession session) async {
    try {
      await session.close();
    } on Object catch (error) {
      _logger.info(
        'A pooled connection did not close cleanly: '
        '${error.runtimeType}',
      );
    }
  }
}

final class _Pooled {
  _Pooled(this.key, this.session);

  final Object key;
  Future<SshSession> session;
  int users = 0;
  Timer? expiry;

  /// Closed once its last user leaves, never handed out again.
  bool broken = false;
}

/// A failure of the transport marks the connection, one of a command does not.
final class _Lease implements SshSession {
  _Lease(this._pool, this._pooled, this._session);

  final SshSessionPool _pool;
  final _Pooled _pooled;
  final SshSession _session;
  bool _released = false;

  Future<T> _watched<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on SshFailure catch (failure) {
      if (_cutsConnection.contains(failure.reason)) _pooled.broken = true;
      rethrow;
    }
  }

  static const Set<SshFailureReason> _cutsConnection = {
    SshFailureReason.timeout,
    SshFailureReason.unreachable,
    SshFailureReason.connectionLost,
    SshFailureReason.passwordExpired,
    SshFailureReason.jumpPasswordExpired,
  };

  @override
  Future<SshCommandResult> run(
    String command, {
    void Function(String chunk)? onOutput,
  }) => _watched(() => _session.run(command, onOutput: onOutput));

  @override
  Future<SshCommandResult> runScript(
    String script, {
    void Function(String chunk)? onOutput,
  }) => _watched(() => _session.runScript(script, onOutput: onOutput));

  @override
  Future<void> uploadFile(String remotePath, List<int> data) =>
      _watched(() => _session.uploadFile(remotePath, data));

  @override
  Future<SshCommandResult> runScriptInContainer(
    String container,
    String script, {
    String shell = 'bash',
  }) => _watched(
    () => _session.runScriptInContainer(container, script, shell: shell),
  );

  @override
  Future<void> uploadTextToContainer(
    String container,
    String text,
    String remotePath, {
    bool append = false,
  }) => _watched(
    () => _session.uploadTextToContainer(
      container,
      text,
      remotePath,
      append: append,
    ),
  );

  @override
  Future<String> readTextFromContainer(String container, String remotePath) =>
      _watched(() => _session.readTextFromContainer(container, remotePath));

  @override
  Future<List<String>> readTextsFromContainer(
    String container,
    List<String> remotePaths,
  ) => _watched(() => _session.readTextsFromContainer(container, remotePaths));

  @override
  Future<bool> answers({required Duration within}) =>
      _session.answers(within: within);

  @override
  Future<HostSystem> hostSystem() => _watched(_session.hostSystem);

  @override
  Future<void> reconnect() => _watched(_session.reconnect);

  @override
  Future<void> close() async {
    if (_released) return;
    _released = true;
    await _pool._release(_pooled);
  }
}
