// Signs in to sshd, with and without PAM, with an expired password and changes it:
//   docker build -t verqis-openssh-trixie test_live/openssh_stand
//   LIVE_SSH_EXPIRY=1 flutter test test_live/ssh_password_expiry_live_test.dart
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/access_key.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/domain/server/server.dart';

import 'live_support.dart';

const String _container = 'verqis-openssh-expiry';
const String _host = '127.0.0.1';

/// The port, and whether its sshd asks PAM.
const List<(int, String)> _stands = [(2231, 'with PAM'), (2232, 'without PAM')];

/// Takes a password only through PAM's keyboard-interactive.
const int _keyboardInteractive = 2233;

const String _start = r'''
ssh-keygen -A >/dev/null
for stand in 2231:yes:no 2232:no:no 2233:yes:yes; do
  port=${stand%%:*}
  rest=${stand#*:}
  pam=${rest%%:*}
  kbd=${rest#*:}
  password=yes
  [ "$kbd" = yes ] && password=no
  printf 'PermitRootLogin yes\nPasswordAuthentication %s\nKbdInteractiveAuthentication %s\nUsePAM %s\nPort %s\n' \
    "$password" "$kbd" "$pam" "$port" > /etc/ssh/sshd_$port.conf
  /usr/sbin/sshd -f /etc/ssh/sshd_$port.conf
done
exec sleep infinity
''';

Future<void> _docker(List<String> arguments) async {
  final result = await Process.run('docker', arguments);
  if (result.exitCode != 0) {
    throw StateError('docker ${arguments.first}: ${result.stderr}');
  }
}

/// Both accounts start every test with a password that must change.
Future<void> _expire() => _docker([
  'exec',
  _container,
  'sh',
  '-c',
  'id alice >/dev/null 2>&1 || useradd -m -s /bin/sh alice; '
      'echo root:old-root-1 | chpasswd; echo alice:old-alice-1 | chpasswd; '
      'chage -d 0 root; chage -d 0 alice',
]);

ServerCredentials _account(int port, String user, String password) =>
    ServerCredentials(userName: user, secretData: password, port: port);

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
  final enabled = liveAsked('LIVE_SSH_EXPIRY');

  setUpAll(() async {
    if (!enabled) return;
    await Process.run('docker', ['rm', '-f', _container]);
    await _docker([
      'run',
      '-d',
      '--name',
      _container,
      '-p',
      '$_host:2231-2233:2231-2233',
      '--entrypoint',
      'sh',
      'verqis-openssh-trixie',
      '-c',
      _start,
    ]);
    await Future<void>.delayed(const Duration(seconds: 2));
  });

  tearDownAll(() async {
    if (enabled) await Process.run('docker', ['rm', '-f', _container]);
  });

  setUp(() async {
    if (enabled) await _expire();
  });

  for (final (port, name) in _stands) {
    group(name, () {
      test('the first command says the password has expired', () async {
        await expectLater(
          _whoAmI(_account(port, 'root', 'old-root-1')),
          throwsA(const SshFailure(SshFailureReason.passwordExpired)),
        );
      }, skip: !enabled);

      test('root is let in by the new password', () async {
        await DartSshSession.changeExpiredPassword(
          hostName: _host,
          credentials: _account(port, 'root', 'old-root-1'),
          newPassword: 'Fresh-Root-9x',
        );

        expect(await _whoAmI(_account(port, 'root', 'Fresh-Root-9x')), 'root');
      }, skip: !enabled);

      test('an account gives its current password first', () async {
        await DartSshSession.changeExpiredPassword(
          hostName: _host,
          credentials: _account(port, 'alice', 'old-alice-1'),
          newPassword: 'Fresh-Alice-9x',
        );

        expect(
          await _whoAmI(_account(port, 'alice', 'Fresh-Alice-9x')),
          'alice',
        );
      }, skip: !enabled);

      test('a password passwd refuses comes back in its words', () async {
        await expectLater(
          DartSshSession.changeExpiredPassword(
            hostName: _host,
            credentials: _account(port, 'alice', 'old-alice-1'),
            newPassword: 'abc',
          ),
          throwsA(
            const SshFailure(
              SshFailureReason.newPasswordRejected,
              said: 'You must choose a longer password.',
            ),
          ),
        );
        await expectLater(
          _whoAmI(_account(port, 'alice', 'old-alice-1')),
          throwsA(const SshFailure(SshFailureReason.passwordExpired)),
        );
      }, skip: !enabled);
    });
  }

  group('keyboard-interactive only', () {
    test('an expired password ends the sign-in as expired', () async {
      await expectLater(
        _whoAmI(_account(_keyboardInteractive, 'root', 'old-root-1')),
        throwsA(const SshFailure(SshFailureReason.passwordExpired)),
      );
    }, skip: !enabled);

    test('the new one is given inside the sign-in, then signs in', () async {
      await DartSshSession.changeExpiredPassword(
        hostName: _host,
        credentials: _account(_keyboardInteractive, 'alice', 'old-alice-1'),
        newPassword: 'Fresh-Alice-9x',
      );

      expect(
        await _whoAmI(
          _account(_keyboardInteractive, 'alice', 'Fresh-Alice-9x'),
        ),
        'alice',
      );
    }, skip: !enabled);
  });

  group('a jump host', () {
    final bastion = _account(2231, 'root', 'old-root-1');
    ServerCredentials through(ServerCredentials jump) => ServerCredentials(
      userName: 'alice',
      secretData: 'old-alice-1',
      port: 2232,
      jumpHost: SshJumpHost(hostName: _host, credentials: jump),
    );

    test('whose password expired is named, not the server', () async {
      await expectLater(
        _whoAmI(through(bastion)),
        throwsA(const SshFailure(SshFailureReason.jumpPasswordExpired)),
      );
    }, skip: !enabled);

    test('given a new password, lets the way through again', () async {
      await DartSshSession.changeExpiredPassword(
        hostName: _host,
        credentials: bastion,
        newPassword: 'Fresh-Root-9x',
      );

      await expectLater(
        _whoAmI(through(_account(2231, 'root', 'Fresh-Root-9x'))),
        throwsA(const SshFailure(SshFailureReason.passwordExpired)),
      );
    }, skip: !enabled);
  });

  group('an account signed in by key', () {
    late ServerCredentials keyed;

    setUp(() async {
      if (!enabled) return;
      final key = await generateSshAccessKey(comment: 'verqis-live');
      await _docker([
        'exec',
        _container,
        'sh',
        '-c',
        'mkdir -p /home/alice/.ssh && '
            'echo "${key.publicLine}" > /home/alice/.ssh/authorized_keys && '
            'chown -R alice /home/alice/.ssh',
      ]);
      keyed = ServerCredentials(
        userName: 'alice',
        secretData: key.privateKeyPem,
        port: 2231,
      );
    });

    test('is held by PAM until the password changes', () async {
      await expectLater(
        _whoAmI(keyed),
        throwsA(const SshFailure(SshFailureReason.passwordExpired)),
      );
    }, skip: !enabled);

    test('changes it with the current password asked', () async {
      await DartSshSession.changeExpiredPassword(
        hostName: _host,
        credentials: keyed,
        newPassword: 'Fresh-Alice-9x',
        currentPassword: 'old-alice-1',
      );

      expect(await _whoAmI(keyed), 'alice');
      expect(await _whoAmI(_account(2231, 'alice', 'Fresh-Alice-9x')), 'alice');
    }, skip: !enabled);
  });
}
