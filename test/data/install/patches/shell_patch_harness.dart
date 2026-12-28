import 'dart:io';

import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../posix_shell.dart';
import '../../ssh/fake_ssh_session.dart';

/// Runs one scenario, which checks its own state, and fails with its output.
typedef Exercise = Future<void> Function(
  String scenario,
  Map<String, String> scripts,
);

/// Registers a fresh sandbox directory for each test of the enclosing group and
/// returns what runs a scenario in it.
Exercise shellSandbox(String? shell) {
  final toolchain = shellEnvironment(shell);
  late Directory sandbox;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('amnezia-shell');
  });

  tearDown(() {
    if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
  });

  return (scenario, scripts) async {
    for (final entry in scripts.entries) {
      final file = File('${sandbox.path}/${entry.key}')
        ..parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    File('${sandbox.path}/scenario.sh').writeAsStringSync(scenario);

    final result = await Process.run(
      shell!,
      boundedScript(shell, ['scenario.sh']),
      workingDirectory: sandbox.path,
      environment: toolchain,
    );

    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  };
}

/// Applies a patch on a fake session and returns the container files by path.
Future<Map<String, String>> filesOf(
  ServerPatch patch,
  Map<String, Object?> settings, {
  DockerContainer docker = DockerContainer.awg2,
  Map<String, String> containerFiles = const {},
}) async {
  final session = FakeSshSession()..containerFiles.addAll(containerFiles);
  session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
  final applied = await patch.apply(
    ServerPatchContext(
      session: session,
      container: ContainerConfig(
        containerName: docker.wireName,
        protocolConfig: OpaqueProtocolConfig(
          server: const {},
          client: const {},
          protocolName: docker.protocol.wireName,
        ),
      ),
      docker: docker,
      settings: settings,
    ),
  );
  return {
    for (final upload in session.containerUploads) upload.path: upload.text,
    if (applied.containerHook.isNotEmpty) 'hook': applied.containerHook,
  };
}

/// Roots an absolute script at the working directory by dropping the slash.
String rooted(String script) {
  final result = script.replaceAllMapped(
    RegExp(r'^(dir|config|ledger)=/', multiLine: true),
    (match) => '${match.group(1)}=',
  );
  expect(
    result,
    isNot(script),
    reason: 'the script declares no dir= or config= to root it at',
  );
  return result;
}
