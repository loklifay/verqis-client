import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/port_forwarding_codec.dart';
import 'package:verqis_client/data/install/access_release.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;

  setUp(() {
    session = FakeSshSession()..answer('go build', stdout: 'portmap-built');
    session.containerFiles[PatchEntrypoint.script] =
        '#!/bin/bash\ntail -f /dev/null\n';
  });

  Future<ContainerConfig> containerWith(PortForwarding forwarding) async =>
      ContainerConfig(
        containerName: DockerContainer.awg2.wireName,
        protocolConfig: await newContainerConfig(DockerContainer.awg2),
        patches: {
          ServerPatchId.portForwarding: encodePortForwarding(forwarding),
        },
      );

  const PortForwarding granted = PortForwarding(
    pool: [PortRange(20000, 20010)],
    grants: {'10.8.1.2': 3, '10.8.1.3': 1},
  );

  Future<ContainerConfig> close(ContainerConfig container, String address) =>
      closePortsTo(
        session: session,
        container: container,
        docker: DockerContainer.awg2,
        addresses: [address],
      );

  test('the connections through a closed port go with it', () async {
    final closed = await close(await containerWith(granted), '10.8.1.2');

    expect(
      decodePortForwarding(closed.settingsOfPatch(ServerPatchId.portForwarding))
          .grants,
      {'10.8.1.3': 1},
    );
    expect(
      session.commands.last,
      allOf(contains('conntrack -D --reply-src'), contains('in 10.8.1.2;')),
    );
  });

  test('a lease the mapper still holds is a failure', () async {
    session.answer(
      'list < /dev/null',
      stdout:
          '[{"external":20004,"internal":20004,"protocol":"udp",'
          '"address":"10.8.1.2","origin":"app",'
          '"created":"2026-12-17T10:00:00Z",'
          '"expires":"2026-12-17T10:03:00Z"}]',
    );

    await expectLater(
      close(await containerWith(granted), '10.8.1.2'),
      throwsA(isA<PatchFailure>()),
    );
  });

  test('an address no port leads to leaves the server alone', () async {
    final container = await containerWith(granted);

    expect(await close(container, '10.8.1.7'), same(container));
    expect(session.commands, isEmpty);
  });
}
