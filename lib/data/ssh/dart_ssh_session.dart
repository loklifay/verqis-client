import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/server/server.dart';
import 'container_runtime.dart';
import 'openssh_look.dart';
import 'password_change.dart';
import 'private_key.dart';
import 'ssh_session.dart';

const AppLogger _logger = AppLogger('ssh');

const Duration _defaultTimeout = Duration(seconds: 30);

/// A channel closed without `exit-status` ran a process killed by a signal,
/// which is not a success.
const int _noExitStatus = -1;

/// The transport never fails on its own, so a peer gone silent behind a NAT
/// would hang a command forever. Far past the slowest install step.
const Duration _defaultCommandCeiling = Duration(minutes: 30);

/// A socket whose peer is gone can wait on its close for as long as TCP does.
const Duration _deadConnectionGrace = Duration(seconds: 5);

/// `passwd` hashes once or twice, so only an unreadable prompt waits longer.
const Duration _passwdCeiling = Duration(minutes: 1);

/// What a connection asks about a server's key. Keyed by host too, or a
/// bastion's key would be accepted for the server behind it.
abstract interface class HostKeyCheck {
  /// Key types already kept for [hostName], offered first as OpenSSH does.
  Future<Set<String>> knownTypes(String hostName);

  /// False ends the connection with `SshFailure(hostKeyRejected)`, an
  /// `AppFailure` thrown ends it with that failure.
  Future<bool> admit(String hostName, String algorithm, String fingerprint);
}

/// The three RSA signature algorithms sign with one key.
String hostKeyType(String algorithm) => switch (algorithm) {
  'rsa-sha2-256' || 'rsa-sha2-512' => 'ssh-rsa',
  _ => algorithm,
};

/// Keeps the order otherwise, so a host with no kept key sees the usual offer.
SSHAlgorithms _knownHostKeysFirst(SSHAlgorithms algorithms, Set<String> known) {
  if (known.isEmpty) return algorithms;
  bool isKnown(SSHHostkeyType type) => known.contains(hostKeyType(type.name));
  return SSHAlgorithms(
    kex: algorithms.kex,
    hostkey: [
      ...algorithms.hostkey.where(isKnown),
      ...algorithms.hostkey.where((type) => !isKnown(type)),
    ],
    cipher: algorithms.cipher,
    mac: algorithms.mac,
    compression: algorithms.compression,
    extInfoBeforeStrictKex: algorithms.extInfoBeforeStrictKex,
  );
}

typedef _Destination = ({
  String hostName,
  ServerCredentials credentials,
  HostKeyCheck? checkHostKey,
  Duration timeout,
  bool asOpenSsh,
});

/// The bastion is held only to close it: the channel dies with the client on
/// top of it, the connection under it does not.
typedef _Connection = ({SSHClient client, SSHClient? bastion});

final class DartSshSession implements SshSession {
  DartSshSession._(this._destination, this._connection, this._commandCeiling);

  static Future<SshSession> connect({
    required String hostName,
    required ServerCredentials credentials,
    HostKeyCheck? checkHostKey,
    Duration timeout = _defaultTimeout,
    Duration commandCeiling = _defaultCommandCeiling,
    bool asOpenSsh = false,
  }) async {
    final destination = (
      hostName: hostName,
      credentials: credentials,
      checkHostKey: checkHostKey,
      timeout: timeout,
      asOpenSsh: asOpenSsh,
    );
    return DartSshSession._(
      destination,
      await _open(destination),
      commandCeiling,
    );
  }

  /// sshd asks to sign in again afterwards, so no session is handed back.
  /// [currentPassword] is for an account signed in by key, which `passwd`
  /// still asks for it unless it is root.
  static Future<void> changeExpiredPassword({
    required String hostName,
    required ServerCredentials credentials,
    required String newPassword,
    String? currentPassword,
    HostKeyCheck? checkHostKey,
    Duration timeout = _defaultTimeout,
    bool asOpenSsh = false,
  }) async {
    final current = isPrivateKey(credentials.secretData)
        ? currentPassword
        : credentials.secretData;
    final signIn = isPrivateKey(credentials.secretData)
        ? null
        : SignInPasswordChange(
            credentials.secretData,
            replacement: newPassword,
          );
    final connection = await _open((
      hostName: hostName,
      credentials: credentials,
      checkHostKey: checkHostKey,
      timeout: timeout,
      asOpenSsh: asOpenSsh,
    ), signIn: signIn);
    try {
      if (signIn?.changed ?? false) return;
      await _answerPasswd(
        connection.client,
        PasswdDialogue(current: current, replacement: newPassword),
      ).timeout(_passwdCeiling);
    } on TimeoutException catch (error, stackTrace) {
      _logger.warning('passwd did not finish', error, stackTrace);
      throw const SshFailure(SshFailureReason.timeout);
    } on Object catch (error, stackTrace) {
      throw sshFailureOf(error, stackTrace, established: true);
    } finally {
      await _closeConnection(connection);
    }
  }

  /// The command is never run: sshd runs `passwd` in its place. A refusal is
  /// not waited out: `passwd` keeps its channel open past our close, and the
  /// caller closes the connection under it.
  static Future<void> _answerPasswd(
    SSHClient client,
    PasswdDialogue dialogue,
  ) async {
    final session = await client.execute('true', pty: const SSHPtyConfig());
    final refused = Completer<void>();
    final ended = Future.wait(<Future<void>>[
      _collect(session.stdout, (chunk) {
        final answer = dialogue.hear(chunk);
        if (answer != null) session.stdin.add(utf8.encode('$answer\n'));
        if (dialogue.refused && !refused.isCompleted) refused.complete();
      }),
      _collect(session.stderr, null),
    ]).then((_) => session.done);
    await Future.any([ended, refused.future]);
    final failure = dialogue.outcome(session.exitCode);
    if (failure == null) return;
    _logger.info('passwd did not take the new password: ${failure.reason}');
    throw failure;
  }

  static Future<_Connection> _open(
    _Destination destination, {
    SignInPasswordChange? signIn,
  }) async {
    final (:hostName, :credentials, :checkHostKey, :timeout, :asOpenSsh) =
        destination;
    final jump = credentials.jumpHost;
    final jumpIdentities = jump == null
        ? null
        : await _identities(jump.credentials.secretData);
    final identities = await _identities(credentials.secretData);

    final bastion = jump == null
        ? null
        : await _authenticated(
            hostName: jump.hostName,
            credentials: jump.credentials,
            identities: jumpIdentities,
            signIn: jumpIdentities == null
                ? SignInPasswordChange(jump.credentials.secretData)
                : null,
            socket: await _openSocket(
              jump.hostName,
              jump.credentials.port,
              timeout,
            ),
            checkHostKey: checkHostKey,
            timeout: timeout,
            asOpenSsh: asOpenSsh,
          ).onError<SshFailure>(
            (_, _) =>
                throw const SshFailure(SshFailureReason.jumpPasswordExpired),
            test: (failure) =>
                failure.reason == SshFailureReason.passwordExpired,
          );

    // Through a channel on the bastion, as `ssh -J` does.
    final SSHSocket socket;
    try {
      socket = bastion == null
          ? await _openSocket(hostName, credentials.port, timeout)
          : await socketThrough(bastion, hostName, credentials.port, timeout);
    } on Object catch (error, stackTrace) {
      if (bastion != null) await closeWithin(bastion.close);
      if (error is AppFailure) rethrow;
      _logger.warning('The connection did not open', error, stackTrace);
      throw const SshFailure(SshFailureReason.unreachable);
    }

    final SSHClient client;
    try {
      client = await _authenticated(
        hostName: hostName,
        credentials: credentials,
        identities: identities,
        signIn: identities == null
            ? signIn ?? SignInPasswordChange(credentials.secretData)
            : null,
        socket: socket,
        checkHostKey: checkHostKey,
        timeout: timeout,
        asOpenSsh: asOpenSsh,
      );
    } on Object {
      if (bastion != null) await closeWithin(bastion.close);
      rethrow;
    }

    return (client: client, bastion: bastion);
  }

  /// The bastion is the caller's to close, a late channel goes with it.
  @visibleForTesting
  static Future<SSHSocket> socketThrough(
    SSHClient bastion,
    String hostName,
    int port,
    Duration timeout,
  ) async {
    try {
      return await bastion.forwardLocal(hostName, port).timeout(timeout);
    } on TimeoutException catch (error, stackTrace) {
      _logger.warning('The bastion did not answer', error, stackTrace);
      throw const SshFailure(SshFailureReason.timeout);
    } on Object catch (error, stackTrace) {
      if (error is SSHChannelOpenError &&
          await _passwordExpiredOn(bastion, timeout)) {
        throw const SshFailure(SshFailureReason.jumpPasswordExpired);
      }
      _logger.warning(
        'The bastion could not reach the server',
        error,
        stackTrace,
      );
      throw const SshFailure(SshFailureReason.unreachable);
    }
  }

  /// sshd refuses to forward for an account whose password must change, and
  /// says why only on a session. A silent one is taken for no answer.
  static Future<bool> _passwordExpiredOn(
    SSHClient client,
    Duration timeout,
  ) async {
    Future<bool> ask() async {
      final session = await client.execute('true');
      final streams = await Future.wait([
        _collect(session.stdout, null),
        _collect(session.stderr, null),
      ]);
      await session.done;
      return saysPasswordExpired(_decode(streams[1]));
    }

    try {
      return await ask().timeout(timeout);
    } on Object catch (error) {
      _logger.info('The bastion ran nothing: ${error.runtimeType}');
      return false;
    }
  }

  static Future<SSHSocket> _openSocket(
    String hostName,
    int port,
    Duration timeout,
  ) async {
    try {
      return await SSHSocket.connect(hostName, port, timeout: timeout);
    } on SocketException catch (error, stackTrace) {
      _logger.warning('Cannot reach the server', error, stackTrace);
      throw const SshFailure(SshFailureReason.unreachable);
    } on TimeoutException catch (error, stackTrace) {
      _logger.warning('Connection timed out', error, stackTrace);
      throw const SshFailure(SshFailureReason.timeout);
    }
  }

  static Future<SSHClient> _authenticated({
    required String hostName,
    required ServerCredentials credentials,
    required List<SSHKeyPair>? identities,
    required SignInPasswordChange? signIn,
    required SSHSocket socket,
    required HostKeyCheck? checkHostKey,
    required Duration timeout,
    required bool asOpenSsh,
  }) async {
    AppFailure? checkFailure;
    final client = SSHClient(
      socket,
      algorithms: _knownHostKeysFirst(
        asOpenSsh ? openSshAlgorithms : const SSHAlgorithms(),
        await checkHostKey?.knownTypes(hostName) ?? const {},
      ),
      ident: asOpenSsh ? openSshIdent : 'DartSSH_2.0',
      username: credentials.userName,
      identities: identities,
      onPasswordRequest: identities == null
          ? () => credentials.secretData
          : null,
      onUserInfoRequest: signIn?.answerPrompts,
      onChangePasswordRequest: signIn?.answer,
      onVerifyHostKey: checkHostKey == null
          ? null
          : (type, fingerprint) async {
              try {
                return await checkHostKey.admit(
                  hostName,
                  type,
                  utf8.decode(fingerprint),
                );
              } on AppFailure catch (failure) {
                checkFailure = failure;
                return false;
              }
            },
      handshakeTimeout: timeout,
      authTimeout: timeout,
    );

    try {
      await client.authenticated;
    } on Object catch (error, stackTrace) {
      await closeWithin(client.close);
      throw checkFailure ??
          signIn?.failure ??
          sshFailureOf(error, stackTrace, established: false);
    }
    return client;
  }

  final _Destination _destination;
  _Connection _connection;
  final Duration _commandCeiling;
  final Random _random = Random.secure();

  SftpClient? _sftp;
  Future<HostSystem>? _hostSystem;

  @override
  Future<SshCommandResult> run(
    String command, {
    void Function(String chunk)? onOutput,
  }) => _run(command, onOutput);

  Future<SshCommandResult> _run(
    String command,
    void Function(String chunk)? onOutput,
  ) => _bounded(() async {
    final session = await _connection.client.execute(remoteShell);
    session.stdin.add(utf8.encode(shellInput(command)));
    await session.stdin.close();
    final streams = await Future.wait(<Future<List<int>>>[
      _collect(session.stdout, onOutput),
      _collect(session.stderr, onOutput),
    ]);
    await session.done;
    final stderr = _decode(streams[1]);
    if (session.exitCode == 1 && saysPasswordExpired(stderr)) {
      throw const SshFailure(SshFailureReason.passwordExpired);
    }
    return SshCommandResult(
      stdout: _decode(streams[0]),
      stderr: stderr,
      exitCode: session.exitCode ?? _noExitStatus,
    );
  });

  /// Maps every error to an `AppFailure`. What timed out is not logged: an
  /// SFTP container's command line carries its credentials.
  Future<T> _bounded<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(_commandCeiling);
    } on TimeoutException catch (error, stackTrace) {
      _logger.warning(
        'Gave up on a command after ${_commandCeiling.inMinutes} min',
        error,
        stackTrace,
      );
      throw const SshFailure(SshFailureReason.timeout);
    } on Object catch (error, stackTrace) {
      throw sshFailureOf(error, stackTrace, established: true);
    }
  }

  @override
  Future<SshCommandResult> runScript(
    String script, {
    void Function(String chunk)? onOutput,
  }) async {
    var result = const SshCommandResult(stdout: '', stderr: '', exitCode: 0);
    for (final command in splitScript(script)) {
      final step = await _run(command, onOutput);
      result = SshCommandResult(
        stdout: '${result.stdout}${step.stdout}',
        stderr: '${result.stderr}${step.stderr}',
        exitCode: step.exitCode,
      );
    }
    return result;
  }

  @override
  Future<void> uploadFile(String remotePath, List<int> data) =>
      _bounded(() async {
        final sftp = _sftp ??= await _connection.client.sftp();
        final file = await sftp.open(
          remotePath,
          mode:
              SftpFileOpenMode.create |
              SftpFileOpenMode.write |
              SftpFileOpenMode.truncate,
        );
        try {
          await file.writeBytes(Uint8List.fromList(data));
        } finally {
          await file.close();
        }
      });

  @override
  Future<SshCommandResult> runScriptInContainer(
    String container,
    String script, {
    String shell = 'bash',
  }) async {
    final remotePath = '/opt/verqis/${_randomName()}.sh';
    await uploadTextToContainer(container, script, remotePath);
    return run(
      (await runtime()).scriptCommand(
        container: container,
        remotePath: remotePath,
        shell: shell,
      ),
    );
  }

  @override
  Future<void> uploadTextToContainer(
    String container,
    String text,
    String remotePath, {
    bool append = false,
  }) async {
    final staged = '/tmp/${_randomName()}.tmp';
    await uploadFile(staged, utf8.encode(text));

    final done = await run(
      (await runtime()).uploadCommand(
        container: container,
        stagedPath: staged,
        remotePath: remotePath,
        append: append,
      ),
    );

    if (containerUploadMissed(done.output)) {
      throw const ServerFailure(ServerFailureReason.containerMissing);
    }
  }

  @override
  Future<String> readTextFromContainer(
    String container,
    String remotePath,
  ) async {
    final result = await run(
      (await runtime()).readCommand(container, remotePath),
    );
    return textOfHex(result.stdout);
  }

  @override
  Future<List<String>> readTextsFromContainer(
    String container,
    List<String> remotePaths,
  ) async {
    if (remotePaths.isEmpty) return const [];
    final result = await run(
      (await runtime()).readAllCommand(container, remotePaths),
    );
    return textsOfReadAll(result.stdout, remotePaths.length);
  }

  @override
  Future<bool> answers({required Duration within}) async {
    final client = _connection.client;
    if (client.isClosed) return false;
    try {
      await client.ping().timeout(within);
      return true;
    } on Object catch (error) {
      _logger.info(
        'An idle connection stopped answering: ${error.runtimeType}',
      );
      return false;
    }
  }

  /// A failed probe is not remembered, so the next call asks again.
  @override
  Future<HostSystem> hostSystem() => _hostSystem ??= _probeHostSystem();

  Future<HostSystem> _probeHostSystem() async {
    try {
      final system = hostSystemOf((await run(hostSystemCommand)).stdout);
      if (system == HostSystem.unsupported) {
        _logger.warning('The server runs neither Linux nor FreeBSD');
      }
      return system;
    } on Object {
      _hostSystem = null;
      rethrow;
    }
  }

  /// The host system stays remembered: the machine is the same one.
  @override
  Future<void> reconnect() async {
    final fresh = await _open(_destination);
    final dead = _connection;
    _connection = fresh;
    _sftp = null;
    await _closeConnection(dead);
  }

  @override
  Future<void> close() async {
    if (_sftp case final sftp?) await closeWithin(sftp.close);
    await _closeConnection(_connection);
  }

  static Future<void> _closeConnection(_Connection connection) async {
    await closeWithin(connection.client.close);
    if (connection.bastion case final bastion?) {
      await closeWithin(bastion.close);
    }
  }

  /// A channel waits for the other side to close it too, which a silent one
  /// never does. The connection under it takes it along.
  @visibleForTesting
  static Future<void> closeWithin(
    Future<void> Function() close, [
    Duration grace = _deadConnectionGrace,
  ]) async {
    try {
      await close().timeout(grace);
    } on Object catch (error) {
      _logger.info('A connection did not close cleanly: ${error.runtimeType}');
    }
  }

  String _randomName() => List.generate(
    16,
    (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[_random.nextInt(36)],
  ).join();
}

/// Null means a password. Only an open key is taken. Read on another isolate,
/// since a version 3 `.ppk` takes half a second, and every error is caught: an
/// unforeseen key format must arrive as a failure, not as a crash.
Future<List<SSHKeyPair>?> _identities(String secret) async {
  if (!isPrivateKey(secret)) return null;
  if (isEncryptedPrivateKey(secret)) {
    throw const SshFailure(SshFailureReason.privateKeyClosed);
  }
  try {
    final key = await Isolate.run(() => readablePrivateKey(secret));
    return SSHKeyPair.fromPem(key.pem, key.passphrase);
  } on AppFailure {
    rethrow;
  } on Object catch (error, stackTrace) {
    _logger.warning('Private key could not be read', error, stackTrace);
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
}

Future<List<int>> _collect(
  Stream<Uint8List> stream,
  void Function(String chunk)? onOutput,
) async {
  final bytes = <int>[];
  // Chunked, so a character split across two packets is not mangled.
  final heard = onOutput == null
      ? null
      : const Utf8Decoder(allowMalformed: true)
            .startChunkedConversion(_Chunks(onOutput));
  await for (final chunk in stream) {
    bytes.addAll(chunk);
    heard?.add(chunk);
  }
  heard?.close();
  return bytes;
}

final class _Chunks implements Sink<String> {
  _Chunks(this.onChunk);

  final void Function(String chunk) onChunk;

  @override
  void add(String data) {
    if (data.isNotEmpty) onChunk(data);
  }

  @override
  void close() {}
}

String _decode(List<int> bytes) => utf8.decode(bytes, allowMalformed: true);

/// Once [established], a dead socket is a lost connection, not a wrong address.
@visibleForTesting
AppFailure sshFailureOf(
  Object error,
  StackTrace stackTrace, {
  required bool established,
}) {
  if (error is AppFailure) return error;
  _logger.warning('SSH call failed', error, stackTrace);
  if (_noMatchingAlgorithm(error)) {
    return const SshFailure(SshFailureReason.algorithmsUnsupported);
  }
  final dropped = established
      ? SshFailureReason.connectionLost
      : SshFailureReason.unreachable;
  return switch (error) {
    SSHHostkeyError() || SSHAuthAbortError(reason: SSHHostkeyError()) =>
      const SshFailure(SshFailureReason.hostKeyRejected),
    SSHKeyDecodeError() => const SshFailure(
      SshFailureReason.privateKeyUnreadable,
    ),
    SSHAuthFailError() => const SshFailure(SshFailureReason.authentication),
    TimeoutException() => const SshFailure(SshFailureReason.timeout),
    SSHSocketError() ||
    SSHStateError() ||
    SSHAuthAbortError() ||
    SSHDisconnectError() ||
    SSHPacketError() ||
    SftpAbortError() ||
    SocketException() => SshFailure(dropped),
    _ => const SshFailure(SshFailureReason.commandFailed),
  };
}

/// No error type of its own: a `StateError` in `SSHInternalError` inside the
/// abort a dropped socket also produces. All six messages start alike.
bool _noMatchingAlgorithm(Object? error) => switch (error) {
  SSHAuthAbortError(:final reason) => _noMatchingAlgorithm(reason),
  SSHInternalError(error: StateError(:final message)) => message.startsWith(
    'No matching ',
  ),
  _ => false,
};
