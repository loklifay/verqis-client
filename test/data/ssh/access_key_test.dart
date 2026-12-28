@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/access_key.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';

import '../posix_shell.dart';

import 'fake_ssh_session.dart';

const ServerCredentials _root = ServerCredentials(
  userName: 'root',
  secretData: 'the password from the hosting company',
);

/// A throwaway key and the fingerprint `ssh-keygen -lf` printed for it, both
/// written by OpenSSH 10.3p1.
const String _knownLine =
    'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMo/oaq69ANQhU3xr54IW9wXmpgO/wPQYBGs'
    'bZ8opODh verqis@Test';
const String _knownFingerprint =
    'SHA256:+VOostZvOETcma1GKLCSgVRbbRkppMPqTn+0enbpB+A';

const String _theirs = 'ssh-rsa AAAAsomebodyelse somebody@their-laptop';
const String _theirsToo = 'ssh-ed25519 AAAAanother colleague@desk';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the pair it generates', () {
    test('the private half is a key `dartssh2` reads', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');

      final pair = SSHKeyPair.fromPem(key.privateKeyPem).single;
      expect(pair.type, 'ssh-ed25519');
    });

    test('the public line is the same key as the private half', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');

      final pair = SSHKeyPair.fromPem(key.privateKeyPem).single;
      final [type, blob, ...comment] = key.publicLine.split(' ');
      expect(type, 'ssh-ed25519');
      expect(base64.decode(blob), pair.toPublicKey().encode());
      expect(comment.join(' '), 'verqis@Test');
    });

    test('two runs are two different keys', () async {
      final first = await generateSshAccessKey(comment: 'verqis@Test');
      final second = await generateSshAccessKey(comment: 'verqis@Test');

      expect(first.publicLine, isNot(second.publicLine));
    });

    test('the fingerprint is the one ssh-keygen prints for the line', () {
      expect(sshKeyFingerprint(_knownLine), _knownFingerprint);
    });

    test('a generated key and its own line agree on the fingerprint', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');

      final fingerprint = sshKeyFingerprint(key.publicLine);
      expect(fingerprint, startsWith('SHA256:'));
      expect(fingerprint, isNot(contains('=')));
      expect(fingerprint, sshKeyFingerprint('${key.publicLine} extra words'));
    });

    test('a line with nothing readable in it has no fingerprint', () {
      expect(sshKeyFingerprint('ssh-ed25519'), isNull);
      expect(sshKeyFingerprint('ssh-ed25519 not-base64!!'), isNull);
      expect(sshKeyFingerprint(''), isNull);
    });

    test('the comment names the device after the prefix', () {
      expect(
        accessKeyComment('Windows 11 (Build 26200)'),
        'verqis@Windows 11 (Build 26200)',
      );
    });

    test('a device name that would break the line is cut down to one', () {
      final comment = accessKeyComment("Pixel\n8 'pro'");

      expect(comment, isNot(contains('\n')));
      expect(comment, isNot(contains("'")));
      expect(comment, startsWith(accessKeyCommentPrefix));
    });
  });

  // A recording fake would pass a script that truncates somebody else's keys.
  test('a line of ours names the device it was issued on', () {
    String deviceOf(String comment) =>
        accessKeyDevice('ssh-ed25519 AAAAanother $comment');

    expect(deviceOf(accessKeyComment('Windows 11 (Pro)')), 'Windows 11 (Pro)');
    expect(deviceOf('amnezia-client@Windows 11'), 'Windows 11');
    expect(accessKeyDevice(_theirs), isEmpty);
  });

  group('against a real shell', () {
    late Directory home;
    late _ShellSession session;

    setUp(() {
      home = Directory.systemTemp.createTempSync('verqis_access_key');
      session = _ShellSession(home, _shell ?? 'sh');
    });

    tearDown(() => home.deleteSync(recursive: true));

    String? read() {
      final file = File('${home.path}/.ssh/authorized_keys');
      return file.existsSync() ? file.readAsStringSync() : null;
    }

    void write(String content) {
      Directory('${home.path}/.ssh').createSync();
      File('${home.path}/.ssh/authorized_keys').writeAsStringSync(content);
    }

    test('an account that never had a ~/.ssh gets one', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');

      await issueAccessKey(session: session, publicLine: key.publicLine);

      expect(Directory('${home.path}/.ssh').existsSync(), isTrue);
      expect(read(), '${key.publicLine}\n');
    });

    test('issuing twice leaves one line', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');

      await issueAccessKey(session: session, publicLine: key.publicLine);
      await issueAccessKey(session: session, publicLine: key.publicLine);

      expect(read(), '${key.publicLine}\n');
    });

    test('the keys already in the file are left where they were', () async {
      write('$_theirs\n$_theirsToo\n');
      final key = await generateSshAccessKey(comment: 'verqis@Test');

      await issueAccessKey(session: session, publicLine: key.publicLine);

      expect(read(), '$_theirs\n$_theirsToo\n${key.publicLine}\n');
    });

    test('a file with no newline at the end does not swallow a key', () async {
      write(_theirs);
      final key = await generateSshAccessKey(comment: 'verqis@Test');

      await issueAccessKey(session: session, publicLine: key.publicLine);

      expect(read(), '$_theirs\n${key.publicLine}\n');
    });

    test('removal takes ours and leaves the rest', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');
      write('$_theirs\n${key.publicLine}\n$_theirsToo\n');

      await removeAccessKey(session: session, publicLine: key.publicLine);

      expect(read(), '$_theirs\n$_theirsToo\n');
    });

    test('removing the only line leaves an empty file, not a gap', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');
      write('${key.publicLine}\n');

      await removeAccessKey(session: session, publicLine: key.publicLine);

      expect(read(), isEmpty);
    });

    test('removing a line that is not there changes nothing', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');
      write('$_theirs\n');

      await removeAccessKey(session: session, publicLine: key.publicLine);

      expect(read(), '$_theirs\n');
    });

    test(
      'removing from an account with no file at all is not a failure',
      () async {
        final key = await generateSshAccessKey(comment: 'verqis@Test');

        await removeAccessKey(session: session, publicLine: key.publicLine);

        expect(read(), isNull);
      },
    );

    test('the scratch file it rewrites through is not left behind', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');
      write('$_theirs\n${key.publicLine}\n');

      await removeAccessKey(session: session, publicLine: key.publicLine);

      expect(
        Directory('${home.path}/.ssh')
            .listSync()
            .map((entry) => entry.uri.pathSegments.last),
        <String>['authorized_keys'],
      );
    });

    test('what it reads back is its own lines, an older client\'s too, and '
        'nobody else\'s', () async {
      final key = await generateSshAccessKey(comment: 'verqis@Test');
      final older = await generateSshAccessKey(
        comment: 'amnezia-client@An older phone',
      );
      write('$_theirs\n${key.publicLine}\n${older.publicLine}\n$_theirsToo\n');

      expect(await readAccessKeyLines(session), <String>[
        key.publicLine,
        older.publicLine,
      ]);
    });

    test('an account with nothing of ours reads back empty', () async {
      write('$_theirs\n');

      expect(await readAccessKeyLines(session), isEmpty);
    });
  }, skip: _shellless);

  group('when the machine refuses', () {
    test('a home directory that cannot be written is a named failure', () {
      final session = FakeSshSession()
        ..answer(
          'mkdir -p ~/.ssh',
          stderr: 'Read-only file system',
          exitCode: 1,
        );

      expect(
        () => issueAccessKey(session: session, publicLine: 'ssh-ed25519 A b'),
        throwsA(const SshFailure(SshFailureReason.accessKeyRefused)),
      );
    });

    test('a removal that could not rewrite the file is a failure', () {
      final session = FakeSshSession()..answer('authorized_keys', exitCode: 1);

      expect(
        () => removeAccessKey(session: session, publicLine: 'ssh-ed25519 A b'),
        throwsA(const SshFailure(SshFailureReason.accessKeyRefused)),
      );
    });
  });

  group('issuing against a second login', () {
    test(
      'the session it proves the key with is opened with that key',
      () async {
        final session = FakeSshSession();
        ServerCredentials? proved;

        final key = await issueAndVerifyAccessKey(
          session: session,
          credentials: _root,
          login: (credentials) async {
            proved = credentials;
            return FakeSshSession();
          },
        );

        expect(proved?.secretData, key.privateKeyPem);
        expect(proved?.userName, _root.userName);
        expect(session.commands.last, contains(key.publicLine));
      },
    );

    test('a login the key does not open takes the line back off', () async {
      final session = FakeSshSession();

      await expectLater(
        issueAndVerifyAccessKey(
          session: session,
          credentials: _root,
          login: (_) async =>
              throw const SshFailure(SshFailureReason.authentication),
        ),
        throwsA(const SshFailure(SshFailureReason.authentication)),
      );
      expect(session.commands.last, contains('grep -vxF'));
    });

    test('the proving session is closed either way', () async {
      final session = FakeSshSession();
      final proof = FakeSshSession();

      await issueAndVerifyAccessKey(
        session: session,
        credentials: _root,
        login: (_) async => proof,
      );

      expect(proof.isClosed, isTrue);
    });
  });
}

final String? _shell = posixShell();
final Object? _shellless = shellSkip(_shell);

/// Runs commands through this machine's shell, with [home] as the account's home.
final class _ShellSession implements SshSession {
  _ShellSession(this.home, this.shell);

  final Directory home;
  final String shell;

  @override
  Future<SshCommandResult> run(
    String command, {
    void Function(String chunk)? onOutput,
  }) async {
    final process = await Process.start(
      shell,
      const <String>[],
      environment: <String, String>{
        ...?shellEnvironment(shell),
        'HOME': home.path.replaceAll(r'\', '/'),
      },
    );
    process.stdin.write(shellInput(command));
    await process.stdin.close();
    final streams = await Future.wait(<Future<String>>[
      process.stdout.transform(utf8.decoder).join(),
      process.stderr.transform(utf8.decoder).join(),
    ]);
    return SshCommandResult(
      stdout: streams[0],
      stderr: streams[1],
      exitCode: await process.exitCode,
    );
  }

  @override
  Future<void> close() async {}

  @override
  Future<SshCommandResult> runScript(
    String script, {
    void Function(String chunk)? onOutput,
  }) => throw UnimplementedError();

  @override
  Future<SshCommandResult> runScriptInContainer(
    String c,
    String s, {
    String shell = 'bash',
  }) => throw UnimplementedError();

  @override
  Future<void> uploadFile(String remotePath, List<int> data) =>
      throw UnimplementedError();

  @override
  Future<void> uploadTextToContainer(
    String container,
    String text,
    String remotePath, {
    bool append = false,
  }) => throw UnimplementedError();

  @override
  Future<String> readTextFromContainer(String container, String remotePath) =>
      throw UnimplementedError();

  @override
  Future<List<String>> readTextsFromContainer(
    String container,
    List<String> remotePaths,
  ) => throw UnimplementedError();

  @override
  Future<bool> answers({required Duration within}) async => true;

  @override
  Future<HostSystem> hostSystem() => throw UnimplementedError();

  @override
  Future<void> reconnect() => throw UnimplementedError();
}
