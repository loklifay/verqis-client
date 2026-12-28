// Issues a key as the share screen does, writing `key.txt`, `awg-key.txt` and
// `awg.conf` into LIVE_OUT for the original client (`bun tools/stand.ts vps issue`):
//   VPS_HOST=... VPS_PORT=... VPS_USER=root VPS_SECRET=... LIVE_OUT=dir LIVE_AWG_PORT=45000 LIVE_XRAY_PORT=45443 flutter test test_live/original_client_live_test.dart

import 'dart:io';

import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/issue_access.dart';
import 'package:verqis_client/data/install/server_installer.dart';
import 'package:verqis_client/data/share/share_export.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final hostName = liveSetting('VPS_HOST');
  final credentials = vpsCredentials(defaultUser: 'root');

  late SshSession session;

  setUp(
    () async => session = await DartSshSession.connect(
      hostName: hostName,
      credentials: credentials,
      checkHostKey: const AnyHostKey(),
    ),
  );
  tearDown(() async => session.close());

  Future<ContainerConfig> install(
    DockerContainer container,
    String port,
  ) async {
    final events = await ServerInstaller(session)
        .installServer(
          hostName: hostName,
          credentials: credentials,
          container: container,
          serverConfig: await newContainerConfig(container, port: port),
        )
        .toList();
    if (events.last case InstallFailed(:final step, :final failure)) {
      fail('${container.wireName} stopped on ${step.name}: $failure');
    }
    return (events.last as InstallSucceeded).server.containers.singleWhere(
      (entry) => entry.containerName == container.wireName,
    );
  }

  Future<ContainerConfig> issue(ContainerConfig installed) async {
    final issued = await issueAndRegisterClient(
      session: session,
      container: installed.container!,
      hostName: hostName,
      serverConfig: installed.protocolConfig,
      name: 'original-check',
      now: DateTime.now(),
    );
    return ContainerConfig(
      containerName: installed.containerName,
      protocolConfig: issued.config,
    );
  }

  test('a key for the original client', () async {
    final out = Directory(liveSetting('LIVE_OUT'))..createSync(recursive: true);
    final awg = await issue(
      await install(
        DockerContainer.awg2,
        liveSetting('LIVE_AWG_PORT', '45000'),
      ),
    );
    final xray = await issue(
      await install(
        DockerContainer.xray,
        liveSetting('LIVE_XRAY_PORT', '45443'),
      ),
    );
    final server = Server(
      id: 'original-check',
      name: 'Verqis stand',
      hostName: hostName,
      containers: [awg, xray],
      defaultContainerName: awg.containerName,
    );
    final policy = TrafficPolicy();

    File('${out.path}/key.txt').writeAsStringSync(
      amneziaPayload(connectionServer(server, [awg, xray], policy: policy))
          .text,
    );
    File('${out.path}/awg-key.txt').writeAsStringSync(
      amneziaPayload(connectionServer(server, [awg], policy: policy)).text,
    );
    final native = nativePayload(server, awg);
    expect(native, isNotNull);
    File('${out.path}/awg.conf').writeAsStringSync(native!.text);
  }, timeout: const Timeout(Duration(minutes: 40)));
}
