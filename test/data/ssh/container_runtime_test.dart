@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../posix_shell.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final String? shell = posixShell();
  final Map<String, String>? toolchain = shellEnvironment(shell);

  group('which system the server runs', () {
    test('uname names Linux and FreeBSD', () {
      expect(hostSystemOf('Linux\n'), HostSystem.linux);
      expect(hostSystemOf('FreeBSD\n'), HostSystem.freeBsd);
    });

    test('any other system is unsupported', () {
      expect(hostSystemOf('OpenBSD\n'), HostSystem.unsupported);
      expect(hostSystemOf('Darwin\n'), HostSystem.unsupported);
      expect(hostSystemOf(''), HostSystem.unsupported);
    });

    test('blank lines before the name do not hide it', () {
      expect(hostSystemOf('\n  FreeBSD  \n'), HostSystem.freeBsd);
    });

    test('only FreeBSD runs the protocol without a container', () {
      expect(HostSystem.freeBsd.runtime, isA<FreeBsdHostRuntime>());
      expect(HostSystem.linux.runtime, isA<DockerRuntime>());
      expect(HostSystem.unsupported.runtime, isA<DockerRuntime>());
    });
  });

  group('the tunnel IPv6 address', () {
    test('Linux reads the global address with its prefix', () {
      const output =
          '4: awg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1376\n'
          '    inet6 fd58:baa6:dead::1/64 scope global\n'
          '       valid_lft forever preferred_lft forever\n';

      expect(
        const DockerRuntime().globalIpv6Of(output),
        'fd58:baa6:dead::1/64',
      );
    });

    test('FreeBSD skips the link-local address', () {
      const output =
          'awg0: flags=10080c1<UP,RUNNING,NOARP,MULTICAST> mtu 1420\n'
          '\tinet6 fe80::a8aa:ff:fe00:1%awg0 prefixlen 64 scopeid 0x3\n'
          '\tinet6 fd58:baa6:dead::1 prefixlen 64\n';

      expect(
        const FreeBsdHostRuntime().globalIpv6Of(output),
        'fd58:baa6:dead::1/64',
      );
    });

    test('FreeBSD without a global address answers null', () {
      const output =
          'awg0: flags=10080c1<UP,RUNNING,NOARP,MULTICAST> mtu 1420\n'
          '\tinet6 fe80::a8aa:ff:fe00:1%awg0 prefixlen 64 scopeid 0x3\n';

      expect(const FreeBsdHostRuntime().globalIpv6Of(output), isNull);
    });
  });

  group('the server awg0.conf a host takes', () {
    const conf =
        '[Interface]\nH1 = 1\nH2 = 2\nH3 = 3\nH4 = 4\n'
        'Jc = 4\n[Peer]\nPublicKey = key\n';

    test('FreeBSD keeps the plain WireGuard types as comments', () {
      expect(
        const FreeBsdHostRuntime().awgServerConf(conf),
        '[Interface]\n# H1 = 1\n# H2 = 2\n# H3 = 3\n# H4 = 4\n'
        'Jc = 4\n[Peer]\nPublicKey = key\n',
      );
    });

    test('FreeBSD leaves a header of its own alone', () {
      const own = '[Interface]\nH1 = 1\nH2 = 1000-2000\nH3 = 33\n';

      expect(
        const FreeBsdHostRuntime().awgServerConf(own),
        '[Interface]\n# H1 = 1\nH2 = 1000-2000\nH3 = 33\n',
      );
    });

    test('a container takes the file as written', () {
      expect(const DockerRuntime().awgServerConf(conf), conf);
    });
  });

  group('what a container command is', () {
    test('everything a container needs travels in one line', () {
      for (final ContainerRuntime runtime in const [
        DockerRuntime(),
        FreeBsdHostRuntime(),
      ]) {
        expect(
          runtime.uploadCommand(
            container: 'amnezia-awg',
            stagedPath: '/tmp/staged.tmp',
            remotePath: '/opt/amnezia/awg/awg0.conf',
            append: true,
          ),
          isNot(contains('\n')),
        );
        expect(
          runtime.scriptCommand(
            container: 'amnezia-awg',
            remotePath: '/opt/amnezia/step.sh',
          ),
          isNot(contains('\n')),
        );
      }
    });

    test('the script runs under the shell it was given', () {
      expect(
        const DockerRuntime().scriptCommand(
          container: 'amnezia-mtproxy',
          remotePath: '/opt/amnezia/step.sh',
          shell: 'sh',
        ),
        contains("'sh /opt/amnezia/step.sh;"),
      );
    });

    test('a FreeBSD host is never asked for docker', () {
      const runtime = FreeBsdHostRuntime();

      expect([
        runtime.exec('amnezia-awg2'),
        runtime.execDetached('amnezia-awg2'),
        runtime.uploadCommand(
          container: 'amnezia-awg2',
          stagedPath: '/tmp/staged.tmp',
          remotePath: '/opt/amnezia/awg/awg0.conf',
          append: false,
        ),
        runtime.scriptCommand(
          container: 'amnezia-awg2',
          remotePath: '/opt/amnezia/step.sh',
        ),
        runtime.readCommand('amnezia-awg2', '/opt/amnezia/awg/awg0.conf'),
        runtime.syncPeersCommand(
          container: 'amnezia-awg2',
          binary: 'awg',
          interface: 'awg0',
          config: '/opt/amnezia/awg/awg0.conf',
        ),
      ], everyElement(isNot(contains('docker'))));
    });
  });

  group('the shell the container commands generate', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('amnezia-container');
      Directory('${sandbox.path}/bin').createSync();
      for (final MapEntry(key: name, value: script) in _stubs.entries) {
        File('${sandbox.path}/bin/$name').writeAsStringSync(script);
      }
      final marked = Process.runSync(
        shell!,
        ['-c', 'chmod +x bin/*'],
        workingDirectory: sandbox.path,
        environment: toolchain,
      );
      expect(marked.exitCode, 0, reason: '${marked.stderr}');
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    /// Runs [command] as a session does, on the shell's stdin, with stubs in place.
    Future<({int exitCode, String output})> exercise(String command) async {
      final process = await Process.start(
        shell!,
        [
          '-c',
          r'CALLS="$PWD/calls.log"; SWALLOWED="$PWD/swallowed.log"; '
              r'export CALLS SWALLOWED; : > "$CALLS"; : > "$SWALLOWED"; '
              r'PATH="$PWD/bin:$PATH"; export PATH; exec sh',
        ],
        workingDirectory: sandbox.path,
        environment: toolchain,
      );
      process.stdin.write(shellInput(command));
      await process.stdin.close();
      final printed = await process.stdout.transform(utf8.decoder).join();
      final complained = await process.stderr.transform(utf8.decoder).join();
      return (exitCode: await process.exitCode, output: '$printed$complained');
    }

    String read(String path) =>
        File('${sandbox.path}/$path').readAsStringSync();

    List<String> calls() => read('calls.log').trim().split('\n');

    test('an upload lands the file and shreds the staged copy', () async {
      File('${sandbox.path}/staged.tmp').writeAsStringSync('the config\n');

      final run = await exercise(
        const DockerRuntime().uploadCommand(
          container: 'amnezia-awg',
          stagedPath: 'staged.tmp',
          remotePath: 'opt/amnezia/awg/awg0.conf',
          append: false,
        ),
      );

      expect(run.exitCode, 0, reason: run.output);
      expect(read('opt/amnezia/awg/awg0.conf'), 'the config\n');
      expect(File('${sandbox.path}/staged.tmp').existsSync(), isFalse);
      expect(calls(), [
        'docker exec -i amnezia-awg mkdir -p opt/amnezia/awg',
        'docker cp staged.tmp amnezia-awg:opt/amnezia/awg/awg0.conf',
        'shred -u staged.tmp',
      ]);
    }, skip: shellSkip(shell));

    test('an append reaches the end of what is already there', () async {
      File('${sandbox.path}/staged.tmp').writeAsStringSync('second\n');
      Directory('${sandbox.path}/opt/amnezia').createSync(recursive: true);
      File('${sandbox.path}/opt/amnezia/list').writeAsStringSync('first\n');

      final run = await exercise(
        const DockerRuntime().uploadCommand(
          container: 'amnezia-awg',
          stagedPath: 'staged.tmp',
          remotePath: 'opt/amnezia/list',
          append: true,
        ),
      );

      expect(run.exitCode, 0, reason: run.output);
      expect(read('opt/amnezia/list'), 'first\nsecond\n');
      expect(File('${sandbox.path}/staged.tmp').existsSync(), isFalse);
    }, skip: shellSkip(shell));

    test('no docker exec is left anything to swallow', () async {
      File('${sandbox.path}/staged.tmp').writeAsStringSync('the config\n');

      await exercise(
        const DockerRuntime().uploadCommand(
          container: 'amnezia-awg',
          stagedPath: 'staged.tmp',
          remotePath: 'opt/amnezia/awg/awg0.conf',
          append: false,
        ),
      );

      expect(read('swallowed.log'), isEmpty);
    }, skip: shellSkip(shell));

    test('a script is taken away and answers with its own code', () async {
      final run = await exercise(
        const DockerRuntime().scriptCommand(
          container: 'amnezia-awg',
          remotePath: 'opt/amnezia/step.sh',
        ),
      );

      expect(run.exitCode, 7, reason: run.output);
      expect(calls(), [
        'docker exec -i amnezia-awg sh -c '
            r'bash opt/amnezia/step.sh; status=$?; '
            r'rm -f opt/amnezia/step.sh; exit $status',
        'bash opt/amnezia/step.sh',
      ]);
    }, skip: shellSkip(shell));

    test('a FreeBSD upload lands the file on the host', () async {
      File('${sandbox.path}/staged.tmp').writeAsStringSync('the config\n');

      final run = await exercise(
        const FreeBsdHostRuntime().uploadCommand(
          container: 'amnezia-awg2',
          stagedPath: 'staged.tmp',
          remotePath: 'opt/amnezia/awg/awg0.conf',
          append: false,
        ),
      );

      expect(run.exitCode, 0, reason: run.output);
      expect(read('opt/amnezia/awg/awg0.conf'), 'the config\n');
      expect(File('${sandbox.path}/staged.tmp').existsSync(), isFalse);
      expect(read('calls.log'), isEmpty);
    }, skip: shellSkip(shell));

    test('a FreeBSD append reaches the end of what is there', () async {
      File('${sandbox.path}/staged.tmp').writeAsStringSync('second\n');
      Directory('${sandbox.path}/opt/amnezia').createSync(recursive: true);
      File('${sandbox.path}/opt/amnezia/list').writeAsStringSync('first\n');

      final run = await exercise(
        const FreeBsdHostRuntime().uploadCommand(
          container: 'amnezia-awg2',
          stagedPath: 'staged.tmp',
          remotePath: 'opt/amnezia/list',
          append: true,
        ),
      );

      expect(run.exitCode, 0, reason: run.output);
      expect(read('opt/amnezia/list'), 'first\nsecond\n');
      expect(File('${sandbox.path}/staged.tmp').existsSync(), isFalse);
    }, skip: shellSkip(shell));

    test('a FreeBSD script answers with its own code and is removed', () async {
      Directory('${sandbox.path}/opt/amnezia').createSync(recursive: true);
      File('${sandbox.path}/opt/amnezia/step.sh').writeAsStringSync('exit 0\n');

      final run = await exercise(
        const FreeBsdHostRuntime().scriptCommand(
          container: 'amnezia-awg2',
          remotePath: 'opt/amnezia/step.sh',
        ),
      );

      expect(run.exitCode, 7, reason: run.output);
      expect(calls(), ['bash opt/amnezia/step.sh']);
      expect(File('${sandbox.path}/opt/amnezia/step.sh').existsSync(), isFalse);
    }, skip: shellSkip(shell));
  });
}

/// `bash` fails with a code nothing else produces, telling the script from the removal.
const Map<String, String> _stubs = <String, String>{
  'sudo': r"""
#!/bin/sh
exec "$@"
""",
  'docker': r"""
#!/bin/sh
echo "docker $*" >> "$CALLS"
case "$1" in
  cp)
    destination=${3#*:}
    cp "$2" "$destination"
    ;;
  exec)
    cat >> "$SWALLOWED"
    shift
    [ "$1" = "-i" ] && shift
    shift
    exec "$@"
    ;;
esac
""",
  'shred': r"""
#!/bin/sh
echo "shred $*" >> "$CALLS"
shift
rm -f "$@"
""",
  'bash': r"""
#!/bin/sh
echo "bash $*" >> "$CALLS"
exit 7
""",
};
