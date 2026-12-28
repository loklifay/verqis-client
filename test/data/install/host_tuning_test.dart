@TestOn('vm')
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/host_tuning.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

import '../posix_shell.dart';
import '../server_script_sandbox.dart';
import '../ssh/fake_ssh_session.dart';

/// What `setup_host_firewall.sh` writes, read off a run of it, is accounted
/// for here.
void main() {
  final script = File('assets/server_scripts/setup_host_firewall.sh')
      .readAsStringSync()
      .replaceAll('/proc/sys/', 'procsys/');

  /// A machine whose current values are [values]. `sysctl -w` refuses the keys
  /// in [refused], as an unprivileged LXC does.
  Future<ScriptSandbox> firewalled({
    Map<String, String> values = const {},
    Set<String> refused = const {},
    int runs = 1,
  }) async {
    final sandbox = ScriptSandbox.create()
      ..passwordlessSudo()
      ..stub('sysctl', '''
[ "\$1" = -w ] || exit 0
case "\$2" in
${[for (final key in refused) '  $key=*) echo "sysctl: permission denied on key $key" >&2; exit 255 ;;'].join('\n')}
esac
echo "\$2" >> "\$SANDBOX/writes"''')
      ..stub('iptables', r'''
action=$1
shift
case $action in
  -C) grep -qxF -- "$*" "$SANDBOX/rules" 2> /dev/null ;;
  -A) echo "$*" >> "$SANDBOX/rules" ;;
esac''');
    for (final MapEntry(:key, :value) in values.entries) {
      sandbox.write('procsys/${key.replaceAll('.', '/')}', '$value\n');
    }
    for (var run = 0; run < runs; run++) {
      await sandbox.runHost(script);
    }
    return sandbox;
  }

  Map<String, String> written(ScriptSandbox sandbox) => {
    if (sandbox.file('writes').existsSync())
      for (final line in sandbox.read('writes').trimRight().split('\n'))
        line.substring(0, line.indexOf('=')): line.substring(
          line.indexOf('=') + 1,
        ),
  };

  const Map<String, String> low = {
    'net.netfilter.nf_conntrack_max': '65536',
    'net.core.rmem_max': '212992',
    'net.core.wmem_max': '212992',
  };

  group('host tuning against the script it doubles', () {
    test('the script still raises the conntrack ceiling', () async {
      expect(
        written(await firewalled(values: low)),
        containsPair('net.netfilter.nf_conntrack_max', '262144'),
      );
    }, skip: sandboxSkip);

    test('every key the script writes is persisted or accounted for', () async {
      final keys = written(await firewalled(values: low)).keys;
      expect(keys, isNotEmpty);

      for (final key in keys) {
        final persisted =
            hostTuningSysctl.contains('\n$key=') ||
            hostTuningHook.contains(key);
        expect(
          persisted || _left.containsKey(key),
          isTrue,
          reason:
              'the script sets $key and nothing here persists it; either add '
              'it to hostTuningSysctl or say in _left why it stays for one '
              'boot only',
        );
      }
    }, skip: sandboxSkip);

    test(
      'what is left out is left out on purpose and is not written twice',
      () async {
        final keys = written(await firewalled(values: low)).keys;
        for (final key in _left.keys) {
          expect(keys, contains(key), reason: '$key is no longer written');
          expect(hostTuningSysctl, isNot(contains('\n$key=')));
        }
      },
      skip: sandboxSkip,
    );

    test('a higher value stays and a lower one is raised', () async {
      final writes = written(
        await firewalled(
          values: {
            ...low,
            'net.core.rmem_max': '268435456',
            'net.netfilter.nf_conntrack_max': '262144',
          },
        ),
      );

      expect(writes, {
        'net.ipv4.ip_forward': '1',
        'net.core.wmem_max': '67108864',
      });
    }, skip: sandboxSkip);

    test('a refused key does not stop the ones after it', () async {
      final writes = written(
        await firewalled(values: low, refused: {'net.core.rmem_max'}),
      );

      expect(writes, containsPair('net.core.wmem_max', '67108864'));
      expect(writes, isNot(contains('net.core.rmem_max')));
    }, skip: sandboxSkip);

    test('the forward rules go in once however often it runs', () async {
      final rules = (await firewalled(runs: 2)).read('rules');

      expect(rules.trimRight().split('\n'), [
        'FORWARD -j DOCKER-USER',
        'FORWARD -j DOCKER-ISOLATION-STAGE-1',
        'FORWARD -o docker0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT',
        'FORWARD -o docker0 -j DOCKER',
        'FORWARD -i docker0 ! -o docker0 -j ACCEPT',
        'FORWARD -i docker0 -o docker0 -j ACCEPT',
      ]);
    }, skip: sandboxSkip);
  });

  group('the file and the hook themselves', () {
    test('the sysctl file carries no key twice', () {
      final keys = RegExp(
        r'^([a-z0-9_.]+)=',
        multiLine: true,
      ).allMatches(hostTuningSysctl).map((match) => match.group(1)!).toList();
      expect(keys.toSet().length, keys.length);
    });

    test('the hook leaves a higher value alone and raises a lower one', () {
      final shell = posixShell();
      if (shell == null) {
        markTestSkipped('no POSIX shell on this machine');
        return;
      }
      final directory = Directory.systemTemp.createTempSync('amnezia-tuning');
      final writes = File('${directory.path}/writes');
      File('${directory.path}/sysctl').writeAsStringSync('''
#!/bin/sh
case "\$1" in
  -n) case "\$2" in
        net.core.rmem_max) echo 268435456 ;;
        net.core.wmem_max) echo 212992 ;;
        *) exit 255 ;;
      esac ;;
  -w) echo "\$2" >> "${writes.path}" ;;
esac
''');
      _fakeUname(directory, '7.3.0');
      File('${directory.path}/hook.sh').writeAsStringSync(hostTuningHook);
      final result = Process.runSync(
        shell,
        <String>[
          '-c',
          r'chmod +x sysctl uname && PATH="$PWD:$PATH" sh hook.sh',
        ],
        workingDirectory: directory.path,
        environment: shellEnvironment(shell),
      );
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(writes.readAsLinesSync(), <String>[
        'net.netfilter.nf_conntrack_max=262144',
        'net.core.wmem_max=67108864',
      ]);
    });

    test('the hook drops TCP with IPv4 options on an unfixed kernel, once', () {
      final shell = posixShell();
      if (shell == null) {
        markTestSkipped('no POSIX shell on this machine');
        return;
      }
      final directory = Directory.systemTemp.createTempSync('amnezia-tuning');
      for (var run = 0; run < 2; run++) {
        final result = _runHook(shell, directory, '6.8.0-45-generic');
        expect(result.exitCode, 0, reason: result.stderr.toString());
      }
      final rules = File('${directory.path}/rules').readAsLinesSync();
      expect(rules, hasLength(1));
      expect(rules.single, startsWith('-t raw -I PREROUTING -p tcp -m u32'));
      expect(rules.single, endsWith('--comment $hostTuningCveComment'));
    });

    test('the hook leaves a fixed kernel and one before 4.4 alone', () {
      final shell = posixShell();
      if (shell == null) {
        markTestSkipped('no POSIX shell on this machine');
        return;
      }
      for (final release in <String>[
        '6.1.190',
        '6.12.113+deb13-amd64',
        '7.3.1',
        '4.3.0',
      ]) {
        final directory = Directory.systemTemp.createTempSync('amnezia-tuning');
        final result = _runHook(shell, directory, release);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        expect(
          File('${directory.path}/calls').existsSync(),
          isFalse,
          reason: '$release is not vulnerable',
        );
      }
    });

    test('the hook reports an iptables that refuses the rule', () {
      final shell = posixShell();
      if (shell == null) {
        markTestSkipped('no POSIX shell on this machine');
        return;
      }
      final directory = Directory.systemTemp.createTempSync('amnezia-tuning');
      final result = _runHook(shell, directory, '6.6.1', refuses: true);
      expect(result.exitCode, isNot(0));
    });

    test('the hook is shell a shell accepts', () {
      final shell = posixShell();
      if (shell == null) {
        markTestSkipped('no POSIX shell on this machine');
        return;
      }
      final file = File(
        '${Directory.systemTemp.createTempSync('amnezia-tuning').path}/hook.sh',
      )..writeAsStringSync(hostTuningHook);
      final result = Process.runSync(shell, <String>[
        '-n',
        file.path,
      ], environment: shellEnvironment(shell));
      expect(result.exitCode, 0, reason: result.stderr.toString());
    });
  });
  group('the tuning asked for by hand', () {
    test('FreeBSD, with no Docker for the agent, is refused', () async {
      final session = FakeSshSession()..system = HostSystem.freeBsd;

      await expectLater(
        applyHostTuning(session),
        throwsA(const ServerFailure(ServerFailureReason.needsDocker)),
      );
      expect(session.uploadedFiles, isEmpty);
    });

    test('an agent that will not come up is a failure here', () async {
      final session = FakeSshSession()..agentStarts = false;

      await expectLater(
        applyHostTuning(session),
        throwsA(const PatchFailure(PatchFailureReason.hostAgentNotRunning)),
      );
    });

    test('a hook the machine refused is told apart from one it took', () async {
      final session = FakeSshSession();
      expect(await applyHostTuning(session), isTrue);

      session.answer(
        'sudo sh /opt/verqis/host-patches/00-host-tuning.sh',
        exitCode: 1,
      );
      expect(await applyHostTuning(session), isFalse);
    });
  });

  group('the tuning an older client left', () {
    FakeSshSession left() => FakeSshSession()
      ..answer(
        'sudo cat $legacyHostTuningSysctlPath',
        stdout: '# amnezia-client host tuning 2\nnet.ipv4.ip_forward=1\n',
      );

    test('is written again under the new name and the old file goes', () async {
      final session = left();

      await refreshHostTuning(session);

      expect(session.commands, contains(endsWith(' $hostTuningSysctlPath')));
      expect(
        session.commands,
        contains('sudo rm -f $legacyHostTuningSysctlPath'),
      );
    });

    test('a file of that name the owner wrote is left alone', () async {
      final session = FakeSshSession()
        ..answer(
          'sudo cat $legacyHostTuningSysctlPath',
          stdout: 'vm.swappiness=10\n',
        );

      await applyHostTuning(session);

      expect(
        session.commands,
        isNot(contains('sudo rm -f $legacyHostTuningSysctlPath')),
      );
    });

    test('a machine without either is not given the tuning', () async {
      final session = FakeSshSession();

      await refreshHostTuning(session);

      expect(session.uploadedFiles, isEmpty);
    });

    test('goes with the new one when the tuning is taken off', () async {
      final session = left();

      await removeHostTuning(session);

      expect(session.commands, contains('sudo rm -f $hostTuningSysctlPath'));
      expect(
        session.commands,
        contains('sudo rm -f $legacyHostTuningSysctlPath'),
      );
    });
  });
}

void _fakeUname(Directory directory, String release) {
  File('${directory.path}/uname').writeAsStringSync('''
#!/bin/sh
echo $release
''');
}

/// `calls` hears every `iptables`, `rules` holds what was inserted.
ProcessResult _runHook(
  String shell,
  Directory directory,
  String release, {
  bool refuses = false,
}) {
  _fakeUname(directory, release);
  File('${directory.path}/sysctl').writeAsStringSync('#!/bin/sh\nexit 0\n');
  File('${directory.path}/iptables').writeAsStringSync('''
#!/bin/sh
echo "\$*" >> calls
case " \$* " in
  *" -C "*) [ -s rules ] ;;
  *" -I "*) ${refuses ? 'exit 2' : r'echo "$*" >> rules'} ;;
esac
''');
  File('${directory.path}/hook.sh').writeAsStringSync(hostTuningHook);
  return Process.runSync(
    shell,
    <String>[
      '-c',
      r'chmod +x sysctl uname iptables && PATH="$PWD:$PATH" sh hook.sh',
    ],
    workingDirectory: directory.path,
    environment: shellEnvironment(shell),
  );
}

/// Keys of the script that are deliberately not in the persisted file, and why.
const Map<String, String> _left = <String, String>{
  'net.netfilter.nf_conntrack_max':
      'needs a module that is not loaded when sysctl.d is read; in the hook',
  'net.core.rmem_max': 'raised, never lowered; in the hook',
  'net.core.wmem_max': 'raised, never lowered; in the hook',
};
