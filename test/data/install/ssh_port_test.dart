@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/ssh_port.dart';
import 'package:verqis_client/data/install/sshd_guard.dart';

import '../posix_shell.dart';
import '../ssh/fake_ssh_session.dart';

/// Ubuntu since 22.10: systemd owns the socket and starts `sshd` per connection.
const String _socketMachine = '''
socket=active
unit=ssh
include=yes
ufw=installed
firewalld=unknown
listening=22
''';

/// A machine that opens the port itself, and keeps no firewall of its own.
const String _daemonMachine = '''
socket=inactive
unit=sshd
include=no
firewalld=unknown
listening=22
''';

void main() {
  group('what holds the port', () {
    test('a socket-activated machine is recognised as one', () {
      final probe = sshPortProbeOf(_socketMachine);

      expect(probe.mechanism, SshPortMechanism.socket);
      expect(probe.unit, 'ssh');
      expect(probe.includesDirectory, isTrue);
      expect(probe.firewalls, {SshFirewall.ufw});
      expect(probe.listening, [22]);
    });

    test('a machine whose daemon opens its own port is told apart', () {
      final probe = sshPortProbeOf(_daemonMachine);

      expect(probe.mechanism, SshPortMechanism.daemon);
      expect(probe.unit, 'sshd');
      expect(probe.includesDirectory, isFalse);
      expect(probe.firewalls, isEmpty);
    });

    // Its state needs root and comes back in the machine's language.
    test('ufw counts once installed, without asking whether it is on', () {
      expect(sshPortProbeOf('${_daemonMachine}ufw=installed\n').firewalls, {
        SshFirewall.ufw,
      });
      expect(sshPortProbeCommand, isNot(contains('ufw status')));
    });

    test('an installed ufw does not hide a running firewalld', () {
      final probe = sshPortProbeOf(
        _socketMachine.replaceAll('firewalld=unknown', 'firewalld=active'),
      );

      expect(probe.firewalls, {SshFirewall.ufw, SshFirewall.firewalld});
      final command = sshPortCommand(port: 2222, probe: probe);
      expect(command, contains('ufw allow 2222/tcp'));
      expect(command, contains('--add-port=2222/tcp'));
    });

    // On NixOS the config is a link into the read-only store.
    test('a config the system declares is told apart', () {
      expect(sshPortProbeOf(_daemonMachine).declared, isFalse);
      expect(sshPortProbeOf('$_daemonMachine\ndeclared=yes').declared, isTrue);
      expect(sshPortProbeCommand, contains('readlink -f /etc/ssh/sshd_config'));
    });

    test('the probe itself reads the port off what ss prints', () async {
      final shell = posixShell();
      final sandbox = Directory.systemTemp.createTempSync('ssh-probe');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      File('${sandbox.path}/scenario.sh').writeAsStringSync('''
mkdir -p bin
printf '#!/bin/sh\nexec "\$@"\n' > bin/sudo
printf '#!/bin/sh\necho "LISTEN 0 4096 0.0.0.0:22 0.0.0.0:* users:((\\\\"sshd\\\\",pid=1239,fd=3),(\\\\"systemd\\\\",pid=1,fd=91))"\necho "LISTEN 0 4096 [::]:22 [::]:* users:((\\\\"sshd\\\\",pid=1239,fd=4))"\n' > bin/ss
chmod +x bin/sudo bin/ss
PATH="\$PWD/bin:\$PATH"
export PATH
$sshPortProbeCommand''');

      final result = await Process.run(
        shell!,
        ['scenario.sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );

      expect(sshPortProbeOf(result.stdout as String).listening, [22]);
    }, skip: shellSkip(posixShell()));

    test('a machine already answering on two ports says so', () {
      final probe = sshPortProbeOf('$_socketMachine\nlistening=2222');

      expect(probe.listening, [22, 2222]);
    });

    test('the probe is one round trip', () async {
      final session = FakeSshSession()
        ..answer('systemctl is-active ssh.socket', stdout: _socketMachine);

      final probe = await probeSshPort(session);

      expect(session.commands, hasLength(1));
      expect(probe.mechanism, SshPortMechanism.socket);
    });
  });

  group('moving the port', () {
    /// `Port` in `sshd_config` is read by nothing on a socket-activated machine.
    test('a socket-activated machine is moved through ListenStream', () {
      final command = sshPortCommand(
        port: 2222,
        probe: sshPortProbeOf(_socketMachine),
      );

      expect(command, contains(sshPortSocketOverride));
      expect(command, contains('ListenStream=0.0.0.0:2222'));
      expect(command, contains('ListenStream=[::]:2222'));
      expect(command, contains('systemctl restart ssh.socket'));
      expect(command, isNot(contains('sshd_config')));
    });

    // Ubuntu's unit binds IPv6 only, so a bare port there refuses IPv4.
    test('each family is named with its own address', () {
      final command = sshPortCommand(
        port: 2222,
        probe: sshPortProbeOf(_socketMachine),
      );

      expect(command, contains('"ListenStream=0.0.0.0:2222"'));
      expect(command, contains('"ListenStream=[::]:2222"'));
      expect(command, isNot(contains('"ListenStream=2222"')));
    });

    test('the list systemd already has is cleared first', () {
      final command = sshPortCommand(
        port: 2222,
        probe: sshPortProbeOf(_socketMachine),
      );

      expect(
        command.indexOf('"ListenStream="'),
        lessThan(command.indexOf('"ListenStream=0.0.0.0:2222"')),
      );
    });

    /// OpenSSH takes the first value, and the include stands at the top.
    test('a machine with an include gets a file of its own', () {
      final command = sshPortCommand(
        port: 2222,
        probe: sshPortProbeOf(
          _socketMachine.replaceAll('socket=active', 'socket=inactive'),
        ),
      );

      expect(command, contains(sshPortConfigFile));
      expect(command, contains('Port 2222'));
      expect(command, contains('systemctl restart ssh'));
    });

    test('a machine without one is edited where the port stands', () {
      final command = sshPortCommand(
        port: 2222,
        probe: sshPortProbeOf(_daemonMachine),
      );

      expect(command, contains('/etc/ssh/sshd_config'));
      expect(command, contains('sed -i'));
      expect(command, contains('systemctl restart sshd'));
    });

    test('a firewall on the machine is told about the new port', () {
      expect(
        sshPortCommand(port: 2222, probe: sshPortProbeOf(_socketMachine)),
        contains('ufw allow 2222/tcp'),
      );
      expect(
        sshPortCommand(port: 2222, probe: sshPortProbeOf(_daemonMachine)),
        isNot(contains('ufw allow')),
      );
    });

    test('the old port is left open', () {
      final command = sshPortCommand(
        port: 2222,
        probe: sshPortProbeOf(_socketMachine),
      );

      expect(command, isNot(contains('deny 22')));
      expect(command, isNot(contains('delete allow 22')));
    });
  });

  group('putting it back', () {
    test('what was written is removed rather than rewritten', () {
      expect(
        sshPortRevertCommand(probe: sshPortProbeOf(_socketMachine), port: 22),
        contains('rm -f $sshPortSocketOverride'),
      );
      expect(
        sshPortRevertCommand(
          probe: sshPortProbeOf(
            _socketMachine.replaceAll('socket=active', 'socket=inactive'),
          ),
          port: 22,
        ),
        contains('rm -f $sshPortConfigFile'),
      );
    });

    test('an edited config is edited back', () {
      final command = sshPortRevertCommand(
        probe: sshPortProbeOf(_daemonMachine),
        port: 22,
      );

      expect(command, contains('Port 22'));
      expect(command, contains('/etc/ssh/sshd_config'));
    });
  });

  group('the guard that puts it back', () {
    test('runs the revert to the old port once the delay is out', () {
      final command = sshPortGuardCommand(
        probe: sshPortProbeOf(_socketMachine),
        port: 22,
      );

      expect(command, contains('--unit=$sshPortGuardUnit'));
      expect(command, contains('--on-active=${SshdGuard.delay.inSeconds}'));
      expect(command, contains('rm -f $sshPortSocketOverride'));
    });

    test('replaces a guard a dead run left rather than stacking one', () {
      final command = sshPortGuardCommand(
        probe: sshPortProbeOf(_socketMachine),
        port: 22,
      );

      expect(
        command.indexOf('systemctl stop $sshPortGuardUnit.timer'),
        lessThan(command.indexOf('systemd-run')),
      );
    });

    test('hands the timer the revert whole, quotes and all', () async {
      final shell = posixShell();
      final sandbox = Directory.systemTemp.createTempSync('ssh-guard');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      final probe = sshPortProbeOf(_daemonMachine);
      final bin = Directory('${sandbox.path}/bin')..createSync();
      File('${bin.path}/sudo').writeAsStringSync('#!/bin/sh\nexec "\$@"\n');
      File('${bin.path}/systemctl').writeAsStringSync('#!/bin/sh\nexit 0\n');
      File('${bin.path}/systemd-run').writeAsStringSync(
        '#!/bin/sh\nfor last; do :; done\nprintf "%s" "\$last" > timer.sh\n',
      );
      File('${sandbox.path}/scenario.sh').writeAsStringSync('''
chmod +x bin/sudo bin/systemctl bin/systemd-run
PATH="\$PWD/bin:\$PATH"
export PATH
${sshPortGuardCommand(probe: probe, port: 22)}''');

      final result = await Process.run(
        shell!,
        ['scenario.sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );

      expect((result.stdout as String).trim(), 'armed');
      expect(
        File('${sandbox.path}/timer.sh').readAsStringSync(),
        sshPortRevertCommand(
          probe: probe,
          port: 22,
        ).trim().replaceAll('\n', '; '),
      );
    }, skip: shellSkip(posixShell()));

    test('a timer that does not stand stops the move', () async {
      await expectLater(
        armSshPortGuard(
          FakeSshSession(),
          probe: sshPortProbeOf(_socketMachine),
          port: 22,
        ),
        throwsA(const ServerFailure(ServerFailureReason.sshGuardFailed)),
      );
    });

    test('stands and stands down when the machine says so', () async {
      final session = FakeSshSession()
        ..answer('systemd-run', stdout: 'armed\n')
        ..answer('is-active --quiet', stdout: 'unarmed\n');

      await armSshPortGuard(
        session,
        probe: sshPortProbeOf(_socketMachine),
        port: 22,
      );
      await standDownSshPortGuard(session);

      expect(session.commands, hasLength(2));
    });

    test('a timer still standing is not taken for stood down', () async {
      await expectLater(
        standDownSshPortGuard(FakeSshSession()),
        throwsA(const ServerFailure(ServerFailureReason.sshGuardFailed)),
      );
    });
  });
}
