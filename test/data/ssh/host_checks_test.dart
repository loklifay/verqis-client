@TestOn('vm')
library;

import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/host_checks.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../posix_shell.dart';
import '../server_script_sandbox.dart';
import 'fake_ssh_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sudo check', () {
    test('a working account gives nothing to report', () {
      expect(sudoFailureOf('$sudoGroupMarker\n', isRoot: false), isNull);
    });

    test('a group only named like sudo is not the group', () {
      expect(
        sudoFailureOf('user : user google-sudoers\n', isRoot: false),
        SshFailureReason.sudoRequired,
      );
    });

    test('root passes without belonging to a group', () {
      expect(sudoFailureOf('Linux vps 6.8.0\n', isRoot: true), isNull);
    });

    test('a missing sudo package is told apart from missing rights', () {
      expect(
        sudoFailureOf('sudo: command not found\n', isRoot: false),
        SshFailureReason.sudoMissing,
      );
    });

    test('uname in the output means sudo itself is there', () {
      expect(
        sudoFailureOf(
          'uname: command not found\n$sudoGroupMarker\n',
          isRoot: false,
        ),
        isNull,
      );
    });

    test('an account outside the group needs rights', () {
      expect(
        sudoFailureOf('user : user\n', isRoot: false),
        SshFailureReason.sudoRequired,
      );
    });

    test('an unreadable home directory is its own answer', () {
      expect(
        sudoFailureOf(
          "$sudoGroupMarker\nsh: 1: cd: can't cd to /home/user\n",
          isRoot: false,
        ),
        SshFailureReason.homeDirectoryUnreadable,
      );
    });

    test('being outside sudoers needs rights', () {
      expect(
        sudoFailureOf(
          '$sudoGroupMarker\nuser is not in the sudoers file.\n',
          isRoot: false,
        ),
        SshFailureReason.sudoRequired,
      );
    });

    test('a password prompt is its own answer', () {
      expect(
        sudoFailureOf(
          '$sudoGroupMarker\nsudo: a password is required\n',
          isRoot: false,
        ),
        SshFailureReason.sudoPasswordRequired,
      );
    });
  });

  group('package manager', () {
    test('only the free marker means free', () {
      expect(packageManagerStateOf('SERVER_FREE\n'), PackageManagerState.free);
      expect(packageManagerStateOf('SERVER_BUSY\n'), PackageManagerState.busy);
    });

    test('an answer without a marker is not taken for a free lock', () {
      expect(packageManagerStateOf('\n'), PackageManagerState.busy);
    });

    test('an unknown package manager is not a server we can install on', () {
      expect(
        packageManagerStateOf('Packet manager not found\nInternal error\n'),
        PackageManagerState.unsupported,
      );
    });

    test(
      'what the login shell writes to stderr does not hold a free server',
      () async {
        final session = FakeSshSession()
          ..answer(
            packageManagerFreeMarker,
            stdout: 'SERVER_FREE\n',
            stderr: 'Could not chdir to home directory /home/user\n',
          );

        expect(
          await checkPackageManager(session, const ScriptRegistry()),
          PackageManagerState.free,
        );
      },
    );
  });

  group('the package manager check script', () {
    /// Runs the script where [manager] is the only package manager, `fuser`
    /// exits with [fuserExit] and the yum pid file holds [pidFile].
    Future<PackageManagerState> stateOn(
      String? manager, {
      int fuserExit = 1,
      String? pidFile,
    }) async {
      final shell = posixShell()!;
      final sandbox = Directory.systemTemp.createTempSync('busy-check');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      File('${sandbox.path}/check.sh').writeAsStringSync(
        File('assets/server_scripts/check_server_is_busy.sh')
            .readAsStringSync()
            .replaceAll('/var/run/yum.pid', 'yum.pid'),
      );
      File('${sandbox.path}/scenario.sh').writeAsStringSync('''
mkdir -p bin
printf '#!/bin/sh\nshift; exec "\$@"\n' > bin/sudo
printf '#!/bin/sh\necho "fuser: noise" >&2\nexit $fuserExit\n' > bin/fuser
${manager == null ? '' : "printf '#!/bin/sh\\nexit 0\\n' > bin/$manager"}
chmod +x bin/*
${pidFile == null ? '' : 'echo "$pidFile" > yum.pid'}
PATH="\$PWD/bin:\$PATH"
export PATH
command() { [ -x "\$PWD/bin/\$2" ]; }
. ./check.sh
''');
      final result = await Process.run(
        shell,
        ['scenario.sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      return packageManagerStateOf('${result.stdout}');
    }

    test('a lock nobody holds is free despite what fuser says', () async {
      expect(await stateOn('apt-get'), PackageManagerState.free);
    }, skip: shellSkip(posixShell()));

    test('a held lock is busy', () async {
      expect(await stateOn('apt-get', fuserExit: 0), PackageManagerState.busy);
    }, skip: shellSkip(posixShell()));

    test('a check that ran out of time is busy', () async {
      expect(
        await stateOn('apt-get', fuserExit: 124),
        PackageManagerState.busy,
      );
    }, skip: shellSkip(posixShell()));

    test('a yum pid file left by a dead process is free', () async {
      expect(
        await stateOn('yum', pidFile: '2147483646'),
        PackageManagerState.free,
      );
    }, skip: shellSkip(posixShell()));

    test('a yum pid file of a running process is busy', () async {
      expect(await stateOn('yum', pidFile: r'$$'), PackageManagerState.busy);
    }, skip: shellSkip(posixShell()));

    test('a machine with none of the five managers is unsupported', () async {
      expect(await stateOn(null), PackageManagerState.unsupported);
    }, skip: shellSkip(posixShell()));

    test('is one command, as the client cuts it', () {
      expect(
        splitScript(
          File('assets/server_scripts/check_server_is_busy.sh')
              .readAsStringSync(),
        ),
        hasLength(1),
      );
    });

    test('says unsupported on its own channel and fails', () async {
      final sandbox = ScriptSandbox.create();

      final run = await sandbox.runHost(
        File('assets/server_scripts/check_server_is_busy.sh')
            .readAsStringSync(),
      );

      expect(run.stdout.trim(), 'Packet manager not found');
      expect(run.exitCode, 1);
      expect(
        packageManagerStateOf(run.stdout),
        PackageManagerState.unsupported,
      );
    }, skip: sandboxSkip);
  });

  group('the sudo check script', () {
    final script = File('assets/server_scripts/check_user_in_sudo.sh')
        .readAsStringSync();

    /// A machine with `apt-get` where the account is [user] in [groups].
    /// `sudo` asks for a password where [password] says so, in English only
    /// under an English or C locale.
    ScriptSandbox machine({
      String user = 'deploy',
      String groups = 'deploy wheel',
      bool password = false,
      bool sudo = true,
      bool manager = true,
    }) {
      final sandbox = ScriptSandbox.create()
        ..stub('whoami', 'echo $user')
        ..stub('id', 'echo "$groups"')
        ..recorder('uname', then: 'echo Linux');
      if (manager) sandbox.recorder('apt-get', then: 'echo "apt 2.7.14"');
      if (!sudo) {
        sandbox.absent('sudo');
      } else if (password) {
        sandbox.stub('sudo', r'''
[ "$1" = -k ] && exit 0
case "${LC_ALL:-$LANG}" in
  C | C.UTF-8 | en_US.UTF-8) echo "sudo: a password is required" >&2 ;;
  *) echo "sudo: требуется пароль" >&2 ;;
esac
exit 1''');
      } else {
        sandbox.passwordlessSudo();
      }
      return sandbox;
    }

    const home = r'HOME=$SANDBOX; export HOME; unset LC_ALL; LANG=ru_RU.UTF-8';

    test('is one command, as the client cuts it', () {
      expect(splitScript(script), hasLength(1));
    });

    test('a member of wheel with passwordless sudo passes', () async {
      final sandbox = machine();

      final run = await sandbox.runHost(script, prelude: home);

      expect(run.stdout, contains(sudoGroupMarker));
      expect(
        sudoFailureOf(run.output, isRoot: false),
        isNull,
        reason: run.output,
      );
      expect(sandbox.calls('apt-get'), ['--version', '--version']);
    }, skip: sandboxSkip);

    test('google-sudoers among the groups changes nothing', () async {
      final run = await machine(groups: 'deploy google-sudoers wheel')
          .runHost(script, prelude: home);

      expect(run.output, isNot(contains('sudoers')));
      expect(
        sudoFailureOf(run.output, isRoot: false),
        isNull,
        reason: run.output,
      );
    }, skip: sandboxSkip);

    test('sudo that asks for a password says so in English', () async {
      final run = await machine(password: true).runHost(script, prelude: home);

      expect(run.output, contains('sudo: a password is required'));
      expect(
        sudoFailureOf(run.output, isRoot: false),
        SshFailureReason.sudoPasswordRequired,
      );
    }, skip: sandboxSkip);

    test('an account outside sudo and wheel needs rights', () async {
      final run = await machine(groups: 'deploy docker')
          .runHost(script, prelude: home);

      expect(run.output, isNot(contains(sudoGroupMarker)));
      expect(
        sudoFailureOf(run.output, isRoot: false),
        SshFailureReason.sudoRequired,
      );
    }, skip: sandboxSkip);

    test('a machine without sudo is told apart', () async {
      final run = await machine(sudo: false).runHost(script, prelude: home);

      expect(
        sudoFailureOf(run.output, isRoot: false),
        SshFailureReason.sudoMissing,
      );
    }, skip: sandboxSkip);

    test('a home directory that is not there is its own answer', () async {
      final run = await machine().runHost(
        script,
        prelude: r'HOME=$SANDBOX/gone; export HOME',
      );

      expect(
        sudoFailureOf(run.output, isRoot: false),
        SshFailureReason.homeDirectoryUnreadable,
      );
    }, skip: sandboxSkip);

    test('root without sudo or a manager asks the system directly', () async {
      final sandbox = machine(
        user: 'root',
        groups: 'root',
        sudo: false,
        manager: false,
      );

      final run = await sandbox.runHost(script, prelude: home);

      expect(sandbox.calls('uname'), ['-a']);
      expect(sudoFailureOf(run.output, isRoot: true), isNull);
    }, skip: sandboxSkip);
  });

  group('port probe', () {
    const lsof = '''
COMMAND   PID USER   FD TYPE DEVICE SIZE/OFF NODE NAME
sshd      701 root    3u IPv4  17284      0t0  TCP *:22 (LISTEN)
awg      1204 root    5u IPv4  19011      0t0  UDP *:51820
''';

    test('a port held on its own transport is taken', () async {
      final session = FakeSshSession()..answer('lsof', stdout: lsof);

      await expectLater(
        checkPortIsFree(session, port: '51820', transportProto: 'udp'),
        throwsA(const ServerFailure(ServerFailureReason.portInUse)),
      );
    });

    test('the other transport does not take the port', () async {
      final session = FakeSshSession()..answer('lsof', stdout: lsof);

      await expectLater(
        checkPortIsFree(session, port: '22', transportProto: 'udp'),
        completes,
      );
    });

    // A bare server often has no lsof.
    test('ss answers where there is no lsof', () async {
      final session = FakeSshSession()
        ..answer(
          'lsof',
          stdout:
              'udp UNCONN 0 0 0.0.0.0:51820 0.0.0.0:* '
              'users:(("amneziawg-go",pid=900,fd=7))\n',
        );

      await expectLater(
        checkPortIsFree(session, port: '51820', transportProto: 'udp'),
        throwsA(const ServerFailure(ServerFailureReason.portInUse)),
      );
      expect(session.commands.single, contains('|| sudo ss -lntupH'));
    });

    test('nothing listening means the port is free', () async {
      await expectLater(
        checkPortIsFree(FakeSshSession(), port: '51820', transportProto: 'udp'),
        completes,
      );
    });
  });

  group('bringing containers back after a reboot', () {
    /// Runs with `docker --version` answering [version], returns what `systemctl` got.
    Future<String> askedWith(String version) async {
      final shell = posixShell()!;
      final sandbox = Directory.systemTemp.createTempSync('podman-restart');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      File('${sandbox.path}/scenario.sh').writeAsStringSync('''
mkdir -p bin
printf '#!/bin/sh\nshift; exec "\$@"\n' > bin/sudo
printf '#!/bin/sh\necho "$version"\n' > bin/docker
printf '#!/bin/sh\necho "\$*" >> systemctl.log\n' > bin/systemctl
chmod +x bin/sudo bin/docker bin/systemctl
: > systemctl.log
PATH="\$PWD/bin:\$PATH"
export PATH
$podmanRestartCommand
''');
      await Process.run(
        shell,
        ['scenario.sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      return File('${sandbox.path}/systemctl.log').readAsStringSync();
    }

    test('podman behind the docker shim gets its restart unit', () async {
      expect(
        await askedWith('podman version 5.7.0'),
        contains('enable podman-restart.service'),
      );
    }, skip: shellSkip(posixShell()));

    test('Docker itself is left alone', () async {
      expect(await askedWith('Docker version 29.1.3, build 1'), isEmpty);
    }, skip: shellSkip(posixShell()));
  });

  group('the kind of machine', () {
    test('NixOS is told apart by what its os-release says', () async {
      final session = FakeSshSession()
        ..answer('/etc/os-release', stdout: 'host=nixos\n');

      expect(await hostKindOf(session), HostKind.nixos);
      expect(hostKindCommand, contains("'ID=\"?nixos\"?'"));
    });

    test('everything else is driven through its package manager', () async {
      expect(await hostKindOf(FakeSshSession()), HostKind.packageManaged);
    });

    test('a declared Docker that answers passes', () async {
      final session = FakeSshSession()
        ..answer('docker info', stdout: 'docker=up\n');

      await expectLater(checkDeclaredDocker(session), completes);
    });

    test('a Docker that does not answer names what to declare', () async {
      final session = FakeSshSession()
        ..answer('docker info', stdout: 'docker=down\n');

      await expectLater(
        checkDeclaredDocker(session),
        throwsA(const ServerFailure(ServerFailureReason.dockerNotDeclared)),
      );
    });
  });

  group('tun probe', () {
    test('the device is asked for after loading the module', () {
      expect(tunProbeCommand, contains('modprobe tun'));
      expect(tunProbeCommand, contains('[ -c /dev/net/tun ]'));
      expect(tunProbeCommand, contains('systemd-detect-virt'));
    });

    test('a machine with the device answers with it', () {
      final probe = tunProbeOf('tun=yes\nvirt=kvm\n');

      expect(probe.device, isTrue);
      expect(probe.virtualization, 'kvm');
    });

    test('a container host names itself for the log', () {
      final probe = tunProbeOf('tun=no\nvirt=openvz\n');

      expect(probe.device, isFalse);
      expect(probe.virtualization, 'openvz');
    });

    test('a server without systemd-detect-virt is still an answer', () {
      final probe = tunProbeOf(
        'modprobe: FATAL: Module tun not found.\ntun=no\nvirt=unknown\n',
      );

      expect(probe.device, isFalse);
      expect(probe.virtualization, 'unknown');
    });

    test('an answer that says nothing is not taken for a device', () {
      expect(tunProbeOf('').device, isFalse);
      expect(tunProbeOf('').virtualization, 'unknown');
    });
  });

  group('tun check', () {
    test('a machine with the device passes', () async {
      final session = FakeSshSession()
        ..answer('modprobe tun', stdout: 'tun=yes\nvirt=kvm\n');

      await expectLater(checkTunDevice(session), completes);
    });

    test('a machine without it is refused before anything is built', () async {
      final session = FakeSshSession()
        ..answer('modprobe tun', stdout: 'tun=no\nvirt=lxc\n');

      await expectLater(
        checkTunDevice(session),
        throwsA(const ServerFailure(ServerFailureReason.tunDeviceMissing)),
      );
    });
  });
}
