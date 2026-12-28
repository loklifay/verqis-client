import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/host_tuning.dart';
import 'package:verqis_client/data/install/server_packages.dart';
import 'package:verqis_client/data/ssh/host_checks.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';

import '../posix_shell.dart';
import '../server_script_sandbox.dart';
import '../ssh/fake_ssh_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;

  setUp(() => session = FakeSshSession());

  group('updating the packages of a server', () {
    test('an update the machine took names its reboot need', () async {
      session.answer(
        packagesUpdatedMarker,
        stdout: 'Dist: debian\n$packagesUpdatedMarker\nREBOOT_REQUIRED=yes\n',
      );

      expect(await updateServerPackages(session), RebootNeed.required);
    });

    test('NixOS is refused before the package manager is asked', () async {
      session.answer(hostKindCommand, stdout: 'host=nixos\n');

      await expectLater(
        updateServerPackages(session),
        throwsA(const ServerFailure(ServerFailureReason.packagesDeclared)),
      );
      expect(session.scripts, isEmpty);
    });

    test('a held package manager is refused and nothing is updated', () async {
      session.answer(packageManagerFreeMarker, stdout: 'SERVER_BUSY\n');

      await expectLater(
        updateServerPackages(session),
        throwsA(const SshFailure(SshFailureReason.packageManagerBusy)),
      );
      expect(
        session.scripts.where((script) => script.contains('dist-upgrade')),
        isEmpty,
      );
    });

    test('a refused upgrade is a failure, not a reboot question', () async {
      session.answer(
        packagesUpdatedMarker,
        stdout: 'Package upgrade exit code: 100\nPACKAGES_UPDATE_FAILED\n',
        exitCode: 1,
      );

      await expectLater(
        updateServerPackages(session),
        throwsA(const ServerFailure(ServerFailureReason.packagesUpdateFailed)),
      );
    });

    test(
      'the tuning hook is rewritten where an install of ours left it',
      () async {
        session
          ..answer(
            packagesUpdatedMarker,
            stdout: '$packagesUpdatedMarker\nREBOOT_REQUIRED=no\n',
          )
          ..answer(
            'sudo cat $hostTuningSysctlPath',
            stdout: '# verqis host tuning 2\nnet.ipv4.ip_forward=1\n',
          );

        expect(await updateServerPackages(session), RebootNeed.notRequired);
        expect(
          session.commands.where((command) => command.contains('host-tuning')),
          isNotEmpty,
        );
      },
    );

    test('a machine without our tuning gets none', () async {
      session.answer(
        packagesUpdatedMarker,
        stdout: '$packagesUpdatedMarker\nREBOOT_REQUIRED=unknown\n',
      );

      expect(await updateServerPackages(session), RebootNeed.unknown);
      expect(
        session.commands.where((command) => command.contains('host-tuning')),
        isEmpty,
      );
    });
  });

  group('the update script', () {
    /// Runs the script where [manager] is the only package manager and its
    /// upgrade, the second call, exits with [managerExit]. `modules`,
    /// `reboot-required` and `stat.txt` stand in for their system paths.
    Future<String> runOn(
      String manager, {
      int managerExit = 0,
      String release = '6.8.0-45-generic',
      List<String> modules = const <String>['6.8.0-45-generic'],
      int bootedAt = 4102444800,
      bool rebootFile = false,
    }) async {
      final shell = posixShell()!;
      final sandbox = Directory.systemTemp.createTempSync('packages-update');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      File('${sandbox.path}/update.sh').writeAsStringSync(
        File('assets/server_scripts/update_server_packages.sh')
            .readAsStringSync()
            .replaceAll('/var/run/reboot-required', 'reboot-required')
            .replaceAll('/run/reboot-required', 'reboot-required')
            .replaceAll('/lib/modules', 'modules')
            .replaceAll('/proc/stat', 'stat.txt'),
      );
      for (final module in modules) {
        File('${sandbox.path}/modules/$module/modules.dep')
          ..createSync(recursive: true)
          ..writeAsStringSync('');
      }
      if (rebootFile) File('${sandbox.path}/reboot-required').createSync();
      File('${sandbox.path}/stat.txt').writeAsStringSync('btime $bootedAt\n');
      File('${sandbox.path}/scenario.sh').writeAsStringSync('''
mkdir -p bin
printf '#!/bin/sh\\nshift; exec "\$@"\\n' > bin/sudo
printf '#!/bin/sh\\necho "\$*" >> calls\\n[ "\$(wc -l < calls)" -lt 2 ] || exit $managerExit\\n' > bin/$manager
printf '#!/bin/sh\\n[ "\$1" = -s ] && echo Linux || echo $release\\n' > bin/uname
chmod +x bin/sudo bin/$manager bin/uname
PATH="\$PWD/bin:\$PATH"
export PATH
command() { [ -x "\$PWD/bin/\$2" ] && echo "\$PWD/bin/\$2"; }
. ./update.sh
''');
      final result = await Process.run(
        shell,
        ['scenario.sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      return '${result.stdout}';
    }

    test('the flag file of Debian and Ubuntu asks for a reboot', () async {
      final output = await runOn('apt-get', rebootFile: true);

      expect(output, contains(packagesUpdatedMarker));
      expect(rebootNeedOf(output), RebootNeed.required);
    }, skip: shellSkip(posixShell()));

    test('a failed upgrade never says it updated', () async {
      final output = await runOn('apt-get', managerExit: 100);

      expect(output, isNot(contains('$packagesUpdatedMarker\n')));
      expect(output, contains('PACKAGES_UPDATE_FAILED'));
    }, skip: shellSkip(posixShell()));

    test(
      'modules of the running kernel untouched since boot need none',
      () async {
        final output = await runOn('dnf');

        expect(rebootNeedOf(output), RebootNeed.notRequired);
      },
      skip: shellSkip(posixShell()),
    );

    test('modules written after boot need a reboot', () async {
      final output = await runOn('pacman', bootedAt: 1);

      expect(rebootNeedOf(output), RebootNeed.required);
    }, skip: shellSkip(posixShell()));

    test('a running kernel whose modules are gone needs a reboot', () async {
      final output = await runOn(
        'pacman',
        modules: const <String>['6.9.1-arch1-1'],
      );

      expect(rebootNeedOf(output), RebootNeed.required);
    }, skip: shellSkip(posixShell()));

    test('a machine without modules of its own cannot tell', () async {
      final output = await runOn('apk', modules: const <String>[]);

      expect(rebootNeedOf(output), RebootNeed.unknown);
    }, skip: shellSkip(posixShell()));

    test('zypper asking for a reboot counts as success', () async {
      final output = await runOn('zypper', managerExit: 102);

      expect(output, contains(packagesUpdatedMarker));
      expect(rebootNeedOf(output), RebootNeed.required);
    }, skip: shellSkip(posixShell()));
  });

  group('the update script as the client runs it', () {
    final script = File('assets/server_scripts/update_server_packages.sh')
        .readAsStringSync();

    test('is one command, as the client cuts it', () {
      expect(splitScript(script), hasLength(1));
    });

    /// zypper answers the index refresh with zero and its upgrades, in turn,
    /// with [upgrades].
    Future<(ScriptRun, List<String>)> zypperAnswering(
      List<int> upgrades,
    ) async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..stub('uname', r'[ "$1" = -s ] && echo Linux || echo 6.8.0-45-generic')
        ..stub('zypper', '''
echo "\$*" >> "\$SANDBOX/zypper.calls"
case \$(wc -l < "\$SANDBOX/zypper.calls") in
  1) exit 0 ;;
${[for (final (index, code) in upgrades.indexed) '  ${index + 2}) exit $code ;;'].join('\n')}
esac
exit 99''');
      final run = await sandbox.runHost(
        script
            .replaceAll('/var/run/reboot-required', 'reboot-required')
            .replaceAll('/run/reboot-required', 'reboot-required')
            .replaceAll('/lib/modules', 'modules'),
      );
      return (run, sandbox.calls('zypper'));
    }

    test('zypper that updated itself is asked once more', () async {
      final (run, calls) = await zypperAnswering([103, 0]);

      expect(calls, hasLength(3));
      expect(calls.skip(1), everyElement(contains('update')));
      expect(run.stdout, contains('$packagesUpdatedMarker\n'));
    }, skip: sandboxSkip);

    test('the second answer of zypper is the one that counts', () async {
      final (run, calls) = await zypperAnswering([103, 1]);

      expect(calls, hasLength(3));
      expect(run.stdout, isNot(contains('$packagesUpdatedMarker\n')));
      expect(run.stdout, contains('PACKAGES_UPDATE_FAILED'));
      expect(run.exitCode, 1);
    }, skip: sandboxSkip);

    test('a refused index refresh starts no upgrade', () async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..recorder('apt-get', exitCode: 100);

      final run = await sandbox.runHost(script);

      expect(sandbox.calls('apt-get'), ['update']);
      expect(run.stdout, contains('PACKAGES_UPDATE_FAILED'));
    }, skip: sandboxSkip);

    test('a machine with no manager it knows is said so', () async {
      final sandbox = ScriptSandbox.create()..stub('uname', 'echo Linux');

      final run = await sandbox.runHost(script);

      expect(run.stdout, contains('Packet manager not found\n'));
      expect(run.stdout, contains('PACKAGES_UPDATE_FAILED'));
      expect(run.exitCode, 1);
      session.answer(packagesUpdatedMarker, stdout: run.stdout, exitCode: 1);
      await expectLater(
        updateServerPackages(session),
        throwsA(
          const ServerFailure(ServerFailureReason.unsupportedDistribution),
        ),
      );
    }, skip: sandboxSkip);
  });
}
