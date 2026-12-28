@TestOn('vm')
library;

import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/detached_host_script.dart';
import 'package:flutter_test/flutter_test.dart';

import '../posix_shell.dart';
import '../ssh/fake_ssh_session.dart';

const String _job = 'probe';

const DetachedPacing _brief = DetachedPacing(
  bound: Duration(milliseconds: 50),
  poll: Duration(milliseconds: 1),
);

void main() {
  final String? shell = posixShell();

  group('a script run apart from the session', () {
    Future<String> run(FakeSshSession session) => runDetachedOnHost(
      session,
      job: _job,
      script: 'echo hello\n',
      pacing: _brief,
    );

    test('hands back what it printed', () async {
      final session = FakeSshSession()..answer('echo hello', stdout: 'hello\n');

      expect(await run(session), 'hello\n');
      expect(session.reconnects, 0);
    });

    test('a host never reached again is a lost connection', () async {
      final session = FakeSshSession()
        ..dropAfter('echo hello', refusedReconnects: 1 << 20);

      await expectLater(
        run(session),
        throwsA(const SshFailure(SshFailureReason.connectionLost)),
      );
    });

    test('a script that never reports is a server too slow', () async {
      final session = FakeSshSession()..detachedFinishes = false;

      await expectLater(
        run(session),
        throwsA(const SshFailure(SshFailureReason.timeout)),
      );
    });

    test('a host that does not start it fails at once', () async {
      final session = FakeSshSession()
        ..answer(
          detachedScriptPath(_job),
          stdout: 'sudo: a password is required\n',
        );

      await expectLater(
        run(session),
        throwsA(const SshFailure(SshFailureReason.commandFailed)),
      );
    });

    test('a refused key is not waited out', () async {
      final session = FakeSshSession()
        ..failWith(
          detachedOutputPath(_job),
          const SshFailure(SshFailureReason.hostKeyRejected),
        );

      await expectLater(
        run(session),
        throwsA(const SshFailure(SshFailureReason.hostKeyRejected)),
      );
    });
  });

  group('the launch on a machine', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('detached');
      final bin = Directory('${sandbox.path}/bin')..createSync();
      File('${bin.path}/sudo').writeAsStringSync('#!/bin/sh\nexec "\$@"\n');
      File('${bin.path}/systemd-run').writeAsStringSync('#!/bin/sh\nexit 1\n');
      if (!Platform.isWindows) {
        Process.runSync('chmod', [
          '+x',
          '${bin.path}/sudo',
          '${bin.path}/systemd-run',
        ]);
      }
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    String root() => sandbox.path.replaceAll(r'\', '/');

    String rooted(String text) =>
        text.replaceAll('$detachedDirectory/', '${root()}/');

    test('outlives its caller and ends its output with the token', () async {
      File(rooted(detachedScriptPath(_job))).writeAsStringSync(
        rooted(detachedWrapper(_job, 'echo hello\nexit 3\necho never')),
      );
      final separator = Platform.isWindows ? ';' : ':';
      final tools =
          shellEnvironment(shell)?['PATH'] ??
          Platform.environment['PATH'] ??
          '';

      final launched = await Process.run(
        shell!,
        ['-c', rooted(detachedLaunchCommand(_job, '0123abcd'))],
        environment: {'PATH': '${sandbox.path}/bin$separator$tools'},
      );

      expect('${launched.stdout}', 'verqis_detached_started=0123abcd\n');
      final output = File(rooted(detachedOutputPath(_job)));
      for (var waited = 0; waited < 100 && !output.existsSync(); waited++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final text = output.readAsStringSync();
      expect(text, 'hello\nverqis_detached=0123abcd\n');
      expect(detachedOutput(text, '0123abcd'), 'hello\n');
      expect(detachedOutput(text, 'fedc3210'), isNull);
    });
  }, skip: shellSkip(shell));
}
