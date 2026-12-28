@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/freebsd_host.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../posix_shell.dart';
import '../ssh/fake_ssh_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what the host check reads', () {
    test('a clean host passes', () {
      final check = freeBsdHostCheckOf(
        'release=14.3-RELEASE\nmachine=amd64\npf=none\n',
      );

      expect(check.release, '14.3-RELEASE');
      expect(check.machine, 'amd64');
      expect(freeBsdHostFailure(check), isNull);
    });

    test('a pf.conf of ours passes', () {
      expect(freeBsdHostFailure(freeBsdHostCheckOf('pf=ours\n')), isNull);
    });

    test('ipfw and the appliances own the firewall', () {
      for (final output in [
        'ipfw=on\npf=none\n',
        'appliance=yes\npf=foreign\n',
      ]) {
        expect(
          freeBsdHostFailure(freeBsdHostCheckOf(output)),
          const ServerFailure(ServerFailureReason.firewallForeign),
        );
      }
    });

    test('someone else\'s pf.conf is left to its owner', () {
      expect(
        freeBsdHostFailure(freeBsdHostCheckOf('pf=foreign\n')),
        const ServerFailure(ServerFailureReason.pfConfigForeign),
      );
    });

    test('an awg0 that is already there is not ours', () {
      expect(
        freeBsdHostFailure(freeBsdHostCheckOf('pf=none\ninterface=present\n')),
        const ServerFailure(ServerFailureReason.tunnelInterfaceTaken),
      );
    });

    test('a check that printed nothing writes no pf.conf over anything', () {
      expect(freeBsdHostCheckOf('').pf, PfConfig.none);
    });
  });

  group('what pkg answered', () {
    test('tools and the module in place pass', () {
      expect(freeBsdPackagesFailure('tools=installed\nkmod=loaded\n'), isNull);
    });

    test('a release without the packages says which releases have them', () {
      expect(
        freeBsdPackagesFailure(
          "No packages available to install matching 'amnezia-kmod'\n",
        ),
        const ServerFailure(ServerFailureReason.freeBsdPackagesMissing),
      );
    });

    test('a jail installs the tools and cannot load the module', () {
      expect(
        freeBsdPackagesFailure(
          'tools=installed\n'
          "kldload: can't load if_amn: Operation not permitted\n",
        ),
        const ServerFailure(ServerFailureReason.kernelModuleRefused),
      );
    });

    test('no tools at all is a failed install', () {
      expect(
        freeBsdPackagesFailure('pkg: Unable to update repository FreeBSD\n'),
        const ServerFailure(ServerFailureReason.freeBsdPackagesFailed),
      );
    });
  });

  group('an obfuscation set for the FreeBSD module', () {
    test('a transport junk it cannot fit is refused before writing', () {
      expect(
        () => requireFreeBsdObfuscation(const {
          ConfigKeys.transportPacketJunkSize: '200',
        }),
        throwsA(
          const ServerFailure(ServerFailureReason.freeBsdTransportJunkTooLarge),
        ),
      );
    });

    test('one that fits goes on', () {
      requireFreeBsdObfuscation(const {
        ConfigKeys.transportPacketJunkSize: '160',
      });
    });
  });

  group('an action that needs Docker', () {
    test('is refused on FreeBSD', () async {
      final session = FakeSshSession()..system = HostSystem.freeBsd;

      expect(
        requireDocker(session),
        throwsA(const ServerFailure(ServerFailureReason.needsDocker)),
      );
    });

    test('goes on under Linux', () async {
      await requireDocker(FakeSshSession());
    });
  });

  group('the host check under a shell', () {
    final String? shell = posixShell();
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('amnezia-freebsd');
      Directory('${sandbox.path}/bin').createSync();
      Directory('${sandbox.path}/etc').createSync();
      for (final MapEntry(key: name, value: script) in _stubs.entries) {
        File('${sandbox.path}/bin/$name').writeAsStringSync(script);
      }
      final marked = Process.runSync(
        shell!,
        ['-c', 'chmod +x bin/*'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      expect(marked.exitCode, 0, reason: '${marked.stderr}');
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    /// The script with the host's `/etc` and `/usr/local` moved into the sandbox.
    Future<FreeBsdHostCheck> check() async {
      final script = (await const ScriptRegistry().freeBsd(
        FreeBsdScript.checkHost,
      )).replaceAll('/usr/local/', 'usr/local/').replaceAll(' /etc/', ' etc/');
      final process = await Process.start(
        shell!,
        ['-c', r'PATH="$PWD/bin:$PATH"; export PATH; exec sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      for (final command in splitScript(script)) {
        process.stdin.write(shellInput(command));
      }
      await process.stdin.close();
      final printed = await process.stdout.transform(utf8.decoder).join();
      await process.exitCode;
      return freeBsdHostCheckOf(printed);
    }

    void writePf(String text) =>
        File('${sandbox.path}/etc/pf.conf').writeAsStringSync(text);

    test('no pf.conf at all', () async {
      expect((await check()).pf, PfConfig.none);
    }, skip: shellSkip(shell));

    test('a pf.conf with both of our anchors', () async {
      writePf('nat-anchor "amnezia/*"\nanchor "amnezia/*"\n');

      expect((await check()).pf, PfConfig.ours);
    }, skip: shellSkip(shell));

    test('a pf.conf with only the filter anchor is not ours', () async {
      writePf('block in all\nanchor "amnezia/*"\n');

      expect((await check()).pf, PfConfig.foreign);
    }, skip: shellSkip(shell));

    test('an awg0.conf somebody wrote by hand takes the interface', () async {
      File('${sandbox.path}/usr/local/etc/amnezia/awg0.conf')
        ..createSync(recursive: true)
        ..writeAsStringSync('[Interface]\n');

      expect((await check()).interfacePresent, isTrue);
    }, skip: shellSkip(shell));

    test('the release and the machine are read', () async {
      final found = await check();

      expect(found.release, '14.3-RELEASE');
      expect(found.machine, 'amd64');
      expect(found.ipfw, isFalse);
      expect(found.interfacePresent, isFalse);
    }, skip: shellSkip(shell));
  });
}

/// A FreeBSD host without ipfw and without an `awg0`.
const Map<String, String> _stubs = <String, String>{
  'freebsd-version': '#!/bin/sh\necho 14.3-RELEASE\n',
  'uname': '#!/bin/sh\necho amd64\n',
  'kldstat': '#!/bin/sh\nexit 1\n',
  'ifconfig': '#!/bin/sh\nexit 1\n',
};
