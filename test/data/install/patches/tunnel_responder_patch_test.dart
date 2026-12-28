import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/obfuscation_handover_codec.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/patches/tunnel_responder_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/obfuscation_handover.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../posix_shell.dart';
import '../../ssh/fake_ssh_session.dart';

const String _conf = '[Interface]\nAddress = 10.8.1.0/24\nListenPort = 55424\n';

const String _prepared = '{"version":1,"obfuscation":{"Jc":"5"}}';

FakeSshSession _server() =>
    FakeSshSession()
      ..containerFiles[containerPathsOf(DockerContainer.awg2).config] = _conf;

ServerPatchContext _context(
  FakeSshSession session, {
  Map<String, Object?> settings = const {},
}) => ServerPatchContext(
  session: session,
  container: ContainerConfig(
    containerName: DockerContainer.awg2.wireName,
    protocolConfig: OpaqueProtocolConfig(
      server: const {},
      client: const {},
      protocolName: DockerContainer.awg2.protocol.wireName,
    ),
  ),
  docker: DockerContainer.awg2,
  settings: settings,
);

String _carried(String hook, String path) {
  final line = hook
      .split('\n')
      .firstWhere((line) => line.endsWith('| base64 -d > $path'));
  return utf8.decode(base64.decode(line.split("'")[1]));
}

void main() {
  const patch = TunnelResponderPatch();
  final preparedPath = TunnelResponderPatch.preparedPath('amnezia-awg2');

  group('laying the responder down', () {
    test('keeps where the container answers', () async {
      final applied = await patch.apply(_context(_server()));

      expect(
        TunnelResponderPatch.sourceOf(applied.settings),
        const ObfuscationSource(
          address: '10.8.1.0',
          port: TunnelResponderPatch.port,
        ),
      );
      expect(TunnelResponderPatch.preparedOf(applied.settings), isNull);
    });

    test('is refused where the tunnel address cannot be read', () async {
      await expectLater(
        patch.apply(_context(FakeSshSession())),
        throwsA(
          isA<PatchFailure>().having(
            (failure) => failure.reason,
            'reason',
            PatchFailureReason.containerUnreachable,
          ),
        ),
      );
    });

    test('listens on the tunnel address alone', () async {
      final applied = await patch.apply(_context(_server()));

      expect(
        applied.containerHook,
        contains('nc -lk -s 10.8.1.0 -p ${TunnelResponderPatch.port} -e '),
      );
    });

    test('takes the port over from an older rule responder', () async {
      final applied = await patch.apply(_context(_server()));

      final hook = applied.containerHook;
      expect(
        hook.indexOf("pkill -f '[m]anaged-rules/serve'"),
        lessThan(hook.indexOf('nc -lk')),
      );
    });
  });

  group('the prepared set', () {
    test('rides in the hook at its container path', () async {
      final applied = await patch.apply(
        _context(
          _server(),
          settings: TunnelResponderPatch.request(prepared: _prepared),
        ),
      );

      expect(_carried(applied.containerHook, '$preparedPath.next'), _prepared);
      expect(TunnelResponderPatch.preparedOf(applied.settings), _prepared);
    });

    test('starts a fresh list of takers only when it changed', () async {
      final applied = await patch.apply(
        _context(
          _server(),
          settings: TunnelResponderPatch.request(prepared: _prepared),
        ),
      );

      expect(
        applied.containerHook,
        contains(
          'cmp -s $preparedPath.next $preparedPath || '
          '{ mv $preparedPath.next $preparedPath; '
          'rm -f ${TunnelResponderPatch.takenPath('amnezia-awg2')}; }',
        ),
      );
    });

    test('none prepared takes the set and its takers off', () async {
      final applied = await patch.apply(_context(_server()));

      expect(
        applied.containerHook,
        contains(
          'rm -f $preparedPath '
          '${TunnelResponderPatch.takenPath('amnezia-awg2')}',
        ),
      );
    });

    test('reads back as the set the devices take', () {
      expect(
        parsePreparedObfuscation(
          preparedObfuscationDocument(const {'Jc': '5', 'Jmin': '10'}),
        ),
        {'Jc': '5', 'Jmin': '10'},
      );
    });

    test('a set the engine would refuse is not taken', () {
      expect(
        parsePreparedObfuscation(
          preparedObfuscationDocument(const {'Jmin': '90', 'Jmax': '10'}),
        ),
        isNull,
      );
      expect(parsePreparedObfuscation('<html>'), isNull);
    });
  });

  group('asking the machine', () {
    test('a listening responder is applied', () async {
      final session = FakeSshSession()
        ..answer('erqis/responder/serve', stdout: 'answering\n');

      expect(await patch.probe(_context(session)), ServerPatchState.applied);
    });

    test('a silent one is absent', () async {
      final session = FakeSshSession()
        ..answer('erqis/responder/serve', stdout: 'silent\n');

      expect(await patch.probe(_context(session)), ServerPatchState.absent);
    });
  });

  group('the responder script', () {
    final String? shell = posixShell();
    final Map<String, String>? toolchain = shellEnvironment(shell);
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('verqis-responder');
      File('${sandbox.path}/serve')
          .writeAsStringSync(tunnelResponderScript('responder'));
      File('${sandbox.path}/responder/obfuscation/amnezia-awg2')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(_prepared);
    });

    tearDown(() => sandbox.deleteSync(recursive: true));

    Future<String> ask(String path) async {
      final process = await Process.start(
        shell!,
        ['serve'],
        workingDirectory: sandbox.path,
        environment: toolchain,
      );
      process.stdin.write('GET $path HTTP/1.1\r\nHost: x\r\n\r\n');
      await process.stdin.close();
      final answer = await process.stdout.transform(utf8.decoder).join();
      await process.exitCode;
      return answer;
    }

    test('answers the prepared set on its path', () async {
      final answer = await ask('/obfuscation/amnezia-awg2');

      expect(answer, startsWith('HTTP/1.0 200 OK\r\n'));
      expect(answer, endsWith('\r\n\r\n$_prepared'));
    }, skip: shellSkip(shell));

    test('answers 404 for rules nobody published', () async {
      expect(await ask('/rules'), startsWith('HTTP/1.0 404 Not Found\r\n'));
    }, skip: shellSkip(shell));

    test('answers rules once they lie beside it', () async {
      File('${sandbox.path}/responder/rules.json').writeAsStringSync('{}');

      expect(await ask('/rules'), endsWith('\r\n\r\n{}'));
    }, skip: shellSkip(shell));

    test('reads nothing outside its directory', () async {
      expect(
        await ask('/obfuscation/../serve'),
        startsWith('HTTP/1.0 404 Not Found\r\n'),
      );
      expect(
        await ask('/obfuscation/amnezia-awg'),
        startsWith('HTTP/1.0 404 Not Found\r\n'),
      );
    }, skip: shellSkip(shell));
  });
}
