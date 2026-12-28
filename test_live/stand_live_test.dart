// Raises a test stand on a bare server: AmneziaWG and XRay with AmneziaDNS
// behind both. The keys, without SSH access, go to a file outside the repository:
//   LIVE_STAND=1 LIVE_STAND_OUT=<file> flutter test test_live/stand_live_test.dart

import 'dart:io';

import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/server_installer.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/install/service_installer.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/service/service_container.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final hostName = liveSetting('VPS_HOST');
  final credentials = vpsCredentials(defaultUser: 'root');

  Future<SshSession> connect() => DartSshSession.connect(
    hostName: hostName,
    credentials: credentials,
    checkHostKey: const AnyHostKey(),
  );

  Future<Server> installed(Stream<InstallProgress> events) async {
    final done = (await events.toList()).last;
    if (done case InstallFailed(:final step, :final failure)) {
      fail('the install stopped on ${step.name}: $failure');
    }
    if (done is! InstallSucceeded) fail('the install ended in $done');
    return done.server;
  }

  test(
    'AmneziaWG and XRay on one machine, both asking AmneziaDNS',
    () async {
      final session = await connect();
      addTearDown(session.close);

      final links = <String>[];
      final servers = <Server>[];
      for (final container in [DockerContainer.awg2, DockerContainer.xray]) {
        final server = await installed(
          ServerInstaller(session).installServer(
            hostName: hostName,
            credentials: credentials,
            container: container,
            serverConfig: await newContainerConfig(container),
            requestedPatches: defaultPatches,
          ),
        );
        servers.add(server);
        links.add(
          '${container.wireName} '
          '${exportServerLink(server.copyWith(name: 'stand ${container.protocol.name}', dns1: AmneziaDns.address))}',
        );
      }

      await installed(
        ServiceInstaller(session).install(
          server: servers.first,
          service: ServiceContainer.amneziaDns,
          settings: const {},
        ),
      );

      final out = liveSetting('LIVE_STAND_OUT');
      expect(out, isNotEmpty, reason: 'LIVE_STAND_OUT names the key file');
      await File(out).writeAsString('${links.join('\n')}\n');
    },
    timeout: const Timeout(Duration(minutes: 40)),
    skip: !liveAsked('LIVE_STAND'),
  );
}
