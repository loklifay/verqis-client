// Turns on the WARP exit of an AmneziaWG container and asks Cloudflare through it
// (`bun tools/stand.ts vps warp`). LIVE_CONTAINER, LIVE_WARP_SERVICES, and
// LIVE_WARP_ONLY_REMOVE=1 to take the exit off and apply nothing:
//   VPS_HOST=... VPS_PORT=... VPS_USER=root VPS_SECRET=... flutter test test_live/warp_exit_live_test.dart

import 'dart:io';

import 'package:verqis_client/data/install/patches/warp_exit_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/traffic/checked_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

/// A name that is no service is refused: the rest would be applied without it.
Set<CheckedService> _servicesNamed(String names) => {
  for (final name in names.split(',').map((name) => name.trim()))
    if (name.isNotEmpty) CheckedService.values.byName(name),
};

void main() {
  final container = liveSetting('LIVE_CONTAINER', 'amnezia-awg2');
  final docker =
      DockerContainer.fromWireName(container) ?? DockerContainer.awg2;
  final services = _servicesNamed(liveSetting('LIVE_WARP_SERVICES', 'chatGpt'));
  final onlyRemove = liveAsked('LIVE_WARP_ONLY_REMOVE');

  late SshSession session;

  setUp(
    () async => session = await DartSshSession.connect(
      hostName: liveSetting('VPS_HOST'),
      credentials: vpsCredentials(defaultUser: 'root'),
      checkHostKey: const AnyHostKey(),
    ),
  );
  tearDown(() async => session.close());

  ServerPatchContext contextOf(Map<String, Object?> settings) =>
      ServerPatchContext(
        session: session,
        container: ContainerConfig(
          containerName: container,
          protocolConfig: OpaqueProtocolConfig(
            server: const {},
            client: const {},
            protocolName: docker.protocol.wireName,
          ),
        ),
        docker: docker,
        settings: settings,
      );

  const patch = WarpExitPatch();

  test(
    'the chosen services leave through WARP',
    () async {
      final settings = await const ServerPatchRunner().apply(
        patch,
        contextOf(WarpExitPatch.encodeServices(services)),
      );
      final context = contextOf(settings);

      expect(await patch.probe(context), ServerPatchState.applied);
      final status = await patch.liveStatus(context);
      if (status case WarpTrace(
        :final answered,
        :final region,
        :final addresses,
      )) {
        stdout.writeln(
          'warp_answered=$answered warp_region=$region '
          'warp_addresses=$addresses',
        );
      }
      expect(
        status,
        isA<WarpTrace>().having((t) => t.answered, 'answered', true),
      );
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: onlyRemove,
  );

  test(
    'the exit is taken off',
    () async {
      final context = contextOf(WarpExitPatch.encodeServices(services));

      await const ServerPatchRunner().remove(patch, context);

      expect(await patch.probe(context), ServerPatchState.absent);
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: onlyRemove ? null : 'set LIVE_WARP_ONLY_REMOVE=1',
  );
}
