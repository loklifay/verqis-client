// Issues and revokes an XRay access, with the server config as it stands and
// with a `log` block. Issuing restarts the container and drops its sessions:
//   LIVE_XRAY_ACCESS=1 flutter test test_live/xray_access_live_test.dart

import 'dart:convert';

import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/container_scan.dart';
import 'package:verqis_client/data/install/issue_access.dart';
import 'package:verqis_client/data/install/xray_server_apply.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

const String _name = 'verqis-live-access';

void main() {
  final asked = liveAsked('LIVE_XRAY_ACCESS');
  final hostName = liveSetting('VPS_HOST');
  final owner = vpsCredentials(defaultUser: 'root');

  Future<SshSession> connect() => DartSshSession.connect(
    hostName: hostName,
    credentials: owner,
    checkHostKey: const AnyHostKey(),
  );

  Future<void> issueAndRevoke(SshSession session) async {
    final scan = await scanServer(session);
    final installed = scan.containers.firstWhere(
      (entry) => entry.container == DockerContainer.xray,
      orElse: () => fail('no XRay container on the server'),
    );
    final serverConfig =
        await readInstalledConfig(session, installed) ??
        fail('the XRay container carries no server config');

    final issued = await issueAndRegisterClient(
      session: session,
      container: DockerContainer.xray,
      hostName: hostName,
      serverConfig: serverConfig,
      name: _name,
      now: DateTime.now(),
    );
    final clientId = issued.clientId ?? fail('no client id was issued');
    await revokeClient(
      session: session,
      container: DockerContainer.xray,
      clientId: clientId,
    );
  }

  test('an access is issued on the config as it stands', () async {
    final session = await connect();
    try {
      await issueAndRevoke(session);
    } finally {
      await session.close();
    }
  }, skip: !asked);

  test('an access is issued with a log block in the config', () async {
    final session = await connect();
    final container = DockerContainer.xray.wireName;
    final path = xrayContainerPaths.config;
    final original = await session.readTextFromContainer(container, path);
    try {
      final document = jsonDecode(original) as Map<String, Object?>;
      document['log'] = {'loglevel': 'warning', 'error': '/tmp/xray.log'};
      await applyXrayServerConfig(
        session,
        DockerContainer.xray,
        '${jsonEncode(document)}\n',
      );
      await issueAndRevoke(session);
    } finally {
      await applyXrayServerConfig(session, DockerContainer.xray, original);
      await session.close();
    }
  }, skip: !asked);
}
