// Turns password sign-in off and on under systemd, past a cloud image's override:
//   docker build -t verqis-sshd-systemd test_live/sshd_systemd_stand
//   LIVE_SSH_PASSWORD_LOGIN=1 flutter test test_live/ssh_password_login_live_test.dart
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/ssh_password_auth.dart';
import 'package:verqis_client/data/ssh/access_key.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/server/server.dart';

import 'live_support.dart';

const String _container = 'verqis-sshd-systemd';
const String _host = '127.0.0.1';
const int _port = 2240;
const ServerCredentials _alice = ServerCredentials(
  userName: 'alice',
  secretData: 'alice-pass-1',
  port: _port,
);

Future<String> _docker(List<String> arguments) async {
  final result = await Process.run('docker', arguments);
  if (result.exitCode != 0) {
    throw StateError('docker ${arguments.first}: ${result.stderr}');
  }
  return '${result.stdout}';
}

Future<String> _onStand(String command) =>
    _docker(['exec', _container, 'sh', '-c', command]);

Future<String> _whoAmI(ServerCredentials credentials) async {
  final session = await DartSshSession.connect(
    hostName: _host,
    credentials: credentials,
  );
  try {
    return (await session.run('id -un')).stdout.trim();
  } finally {
    await session.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enabled = liveAsked('LIVE_SSH_PASSWORD_LOGIN');
  late ServerCredentials root;
  late SshSession session;

  setUpAll(() async {
    if (!enabled) return;
    await Process.run('docker', ['rm', '-f', _container]);
    await _docker([
      'run',
      '-d',
      '--name',
      _container,
      '--privileged',
      '--cgroupns=host',
      '-v',
      '/sys/fs/cgroup:/sys/fs/cgroup:rw',
      '-p',
      '$_host:$_port:22',
      'verqis-sshd-systemd',
    ]);
    for (var attempt = 0; attempt < 30; attempt++) {
      final state = await Process.run('docker', [
        'exec',
        _container,
        'systemctl',
        'is-active',
        'ssh.service',
      ]);
      if ('${state.stdout}'.trim() == 'active') break;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    final key = await generateSshAccessKey(comment: 'verqis-live');
    await _onStand(
      'mkdir -p /root/.ssh && echo "${key.publicLine}" > '
      '/root/.ssh/authorized_keys && '
      'useradd -m -s /bin/sh alice && echo alice:alice-pass-1 | chpasswd',
    );
    root = ServerCredentials(
      userName: 'root',
      secretData: key.privateKeyPem,
      port: _port,
    );
  });

  tearDownAll(() async {
    if (enabled) await Process.run('docker', ['rm', '-f', _container]);
  });

  setUp(() async {
    if (!enabled) return;
    session = await DartSshSession.connect(hostName: _host, credentials: root);
    await session.run(sshPasswordAuthOnCommand);
  });

  tearDown(() async {
    if (!enabled) return;
    await session.run(sshPasswordAuthOnCommand);
    await session.close();
  });

  Future<SshSession> byKey() =>
      DartSshSession.connect(hostName: _host, credentials: root);

  test('turned off, the cloud image\'s own yes does not outvote it', () async {
    expect(await _whoAmI(_alice), 'alice');

    await turnPasswordLoginOff(session: session, login: byKey);

    expect((await probeSshPasswordAuth(session)).passwordLogin, isFalse);
    await expectLater(
      _whoAmI(_alice),
      throwsA(const SshFailure(SshFailureReason.authentication)),
    );
    expect(await _whoAmI(root), 'root');
    expect(
      await _onStand('systemctl is-active verqis-ssh-auth-guard.timer || true'),
      isNot(startsWith('active')),
    );
  }, skip: !enabled);

  test('turned back on, a password signs in again', () async {
    await turnPasswordLoginOff(session: session, login: byKey);

    await session.run(sshPasswordAuthOnCommand);

    expect(await _whoAmI(_alice), 'alice');
  }, skip: !enabled);

  test('a key the new session cannot use gives the password back', () async {
    await expectLater(
      turnPasswordLoginOff(
        session: session,
        login: () => throw const SshFailure(SshFailureReason.authentication),
      ),
      throwsA(const SshFailure(SshFailureReason.authentication)),
    );

    expect(await _whoAmI(_alice), 'alice');
  }, skip: !enabled);

  test('without the include, the block goes on top of sshd_config', () async {
    await _onStand(
      r"sed -i 's|^Include /etc/ssh/sshd_config.d/\*.conf|#&|' "
      '/etc/ssh/sshd_config',
    );
    addTearDown(
      () => _onStand(
        r"sed -i 's|^#\(Include /etc/ssh/sshd_config.d/\*.conf\)|\1|' "
        '/etc/ssh/sshd_config',
      ),
    );

    await turnPasswordLoginOff(session: session, login: byKey);

    expect(
      await _onStand('head -1 /etc/ssh/sshd_config'),
      startsWith('# verqis-auth begin'),
    );
    await expectLater(
      _whoAmI(_alice),
      throwsA(const SshFailure(SshFailureReason.authentication)),
    );

    await session.run(sshPasswordAuthOnCommand);

    expect(
      await _onStand('cat /etc/ssh/sshd_config'),
      isNot(contains('verqis')),
    );
    expect(await _whoAmI(_alice), 'alice');
  }, skip: !enabled);
}
