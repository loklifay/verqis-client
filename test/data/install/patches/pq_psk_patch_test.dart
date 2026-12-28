import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/patches/pq_psk_ledger.dart';
import 'package:verqis_client/data/install/patches/pq_psk_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

/// The sources as they are on disk, without the asset bundle.
final PqPskPatch _patch = PqPskPatch(
  scripts: ScriptRegistry((key) => File(key).readAsString()),
);

const ContainerConfig _container = ContainerConfig(
  containerName: 'amnezia-awg2',
  protocolConfig: OpaqueProtocolConfig(
    server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
    client: {'client_ip': '10.8.1.2/32'},
    protocolName: 'awg',
  ),
);

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf() => ServerPatchContext(
    session: session,
    container: _container,
    docker: DockerContainer.awg2,
  );

  setUp(() {
    session = FakeSshSession();
  });

  test('it is offered on the AmneziaWG containers that run amneziawg-go', () {
    expect(_patch.containers, {DockerContainer.awg2, DockerContainer.awgAlt});
  });

  group('applying', () {
    test('every source rides to the machine and the peer is built', () async {
      session.answer('go build', stdout: 'pqpsk-peer-built\n');

      final applied = await _patch.apply(contextOf());

      final staged = session.uploadedFiles.values
          .map((data) => utf8.decode(data))
          .toList();
      expect(staged.length, pqpskPeerSources.length);
      expect(staged.any((text) => text.contains('package ephemeral')), isTrue);
      for (final name in pqpskPeerSources) {
        expect(
          session.commands.any(
            (command) => command.contains(
              '${PqPskPatch.directoryOf('amnezia-awg2')}/src/$name',
            ),
          ),
          isTrue,
          reason: name,
        );
      }
      final build = session.commands.singleWhere(
        (command) => command.contains('go build'),
      );
      const directory = '/opt/verqis/pqpsk/amnezia-awg2';
      expect(
        build,
        'sudo docker run --rm -v $directory/src:/src -w /src '
        '-e CGO_ENABLED=0 -e GOTOOLCHAIN=local '
        'docker.io/library/golang:1.27.5-alpine go build -p 1 -trimpath '
        '-ldflags="-s -w" -o /src/peer.bin ./peer < /dev/null 2>&1 '
        '&& sudo install -m 0755 $directory/src/peer.bin $directory/peer '
        '&& sudo rm -f $directory/src/peer.bin '
        '&& echo pqpsk-peer-built',
      );
      expect(
        session.commands.where((command) => command.contains('install -D')),
        everyElement(contains('-m 0644 ')),
      );
      expect(applied.hostHook, isNotEmpty);
      expect(applied.containerHook, isEmpty);
    });

    test('a build that did not finish is a refusal', () async {
      session.answer('go build', stdout: 'Unable to find image\n');

      await expectLater(
        _patch.apply(contextOf()),
        throwsA(
          isA<ServerFailure>().having(
            (failure) => failure.reason,
            'reason',
            ServerFailureReason.dockerFailed,
          ),
        ),
      );
    });

    test('the hook puts the binary in and starts it on the interface', () {
      final hook = PqPskPatch.hostHook(contextOf());

      expect(hook, contains('docker cp'));
      expect(hook, contains('amnezia-awg2:${PqPskPatch.binaryInContainer}'));
      expect(
        hook,
        contains(
          'docker exec -d amnezia-awg2 ${PqPskPatch.binaryInContainer} '
          '-interface awg0 -ledger $pqPskLedgerPath',
        ),
      );
      expect(hook, contains('< /dev/null'));
    });
  });

  group('asking the machine', () {
    test('a running peer is applied', () async {
      session.answer('pgrep', stdout: 'running\n');
      expect(await _patch.probe(contextOf()), ServerPatchState.applied);
    });

    test('a binary with nothing running is absent', () async {
      session.answer('pgrep', stdout: 'stopped\n');
      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });

    test('an answer that is neither is unknown', () async {
      expect(await _patch.probe(contextOf()), ServerPatchState.unknown);
    });
  });

  test('removing stops the peer and takes its files away', () async {
    await _patch.remove(contextOf());

    final command = session.commands.single;
    expect(command, contains('pkill -f ${PqPskPatch.binaryInContainer}'));
    expect(
      command,
      contains('rm -rf ${PqPskPatch.directoryOf('amnezia-awg2')}'),
    );
  });

  group('what a session is told', () {
    test('nothing where the patch is not applied', () {
      expect(pqPskBlock(_container), isNull);
    });

    test('the gateway of the tunnel and the port of the peer', () {
      final patched = ContainerConfig(
        containerName: _container.containerName,
        protocolConfig: _container.protocolConfig,
        patches: const {ServerPatchId.pqPsk: {}},
      );

      expect(pqPskBlock(patched), {
        'address': '10.8.1.0',
        'port': PqPskPatch.port,
      });
    });
  });
}
