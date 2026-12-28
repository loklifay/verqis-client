import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/multihop_codec.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/multihop_chain.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _serverPublicKey = 'c2VydmVyUHVibGljS2V5MDAwMDAwMDAwMDAwMDAwMD0=';
const String _presharedKey = 'cHJlc2hhcmVkS2V5MDAwMDAwMDAwMDAwMDAwMDAwMDA9';

/// The stock entrypoint of the container, for the wrapper to wrap.
const String _stockEntrypoint =
    '#!/bin/bash\nawg-quick up awg0\ntail -f /dev/null\n';

/// The exit: a container that issues an access unaware it is a chain.
FakeSshSession _exitSession() {
  final session = FakeSshSession()..answer('grep AllowedIPs', stdout: '');
  session.containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'] =
      '$_serverPublicKey\n';
  session.containerFiles['/opt/amnezia/awg/wireguard_psk.key'] =
      '$_presharedKey\n';
  return session;
}

FakeSshSession _entrySession() {
  final session = FakeSshSession()
    ..answer('command -v awg-quick', stdout: 'ready\n');
  session.containerFiles['/opt/amnezia/start.sh'] = _stockEntrypoint;
  return session;
}

Server _server(String id, String name, String host) => Server(
  id: id,
  name: name,
  hostName: host,
  containers: const [],
  credentials: const ServerCredentials(userName: 'root', secretData: 'x'),
);

Future<ChainEnd> _end(
  FakeSshSession session,
  Server server, {
  Map<String, Object?> patches = const {},
}) async => (
  session: session,
  server: server,
  container: ContainerConfig(
    containerName: DockerContainer.awg2.wireName,
    protocolConfig: await newContainerConfig(DockerContainer.awg2),
    patches: patches.isEmpty ? const {} : {ServerPatchId.multihop: patches},
  ),
);

/// The rows of the table of accesses the exit was left holding.
List<Map<String, Object?>> _tableOf(FakeSshSession session) {
  final written = session.containerFiles['/opt/amnezia/awg/clientsTable'];
  if (written == null) return const [];
  return [
    for (final entry in jsonDecode(written) as List)
      entry as Map<String, Object?>,
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final DateTime now = DateTime.utc(2026, 9, 6, 12);
  final Server entryServer = _server('entry-id', 'Berlin', '203.0.113.10');
  final Server exitServer = _server('exit-id', 'Oslo', '198.51.100.7');

  group('raising a chain', () {
    test('the exit issues first, and the entry is patched onto it', () async {
      final exit = _exitSession();
      final entry = _entrySession();

      final link = await enableChain(
        await _end(entry, entryServer),
        await _end(exit, exitServer),
        addresses: const ['10.8.1.2'],
        now: now,
      );

      expect(link.exitServerId, 'exit-id');
      expect(link.exitContainer, DockerContainer.awg2.wireName);
      expect(link.address, isNotEmpty);
      expect(link.config, contains('Table = off'));
      expect(link.addresses, const ['10.8.1.2']);
      expect(
        entry.containerUploads.map((upload) => upload.path),
        contains('/opt/amnezia/awg/multihop/hop0.conf'),
      );
    });

    test('the row on the exit names the entry it belongs to', () async {
      final exit = _exitSession();

      await enableChain(
        await _end(_entrySession(), entryServer),
        await _end(exit, exitServer),
        addresses: const ['10.8.1.2'],
        now: now,
      );

      final row = _tableOf(exit).single;
      final data = row['userData']! as Map<String, Object?>;
      expect(data['clientName'], 'MultiHop: Berlin');
      expect(data[multihopEntryKey], 'entry-id');
    });

    test('a refusal on the entry takes the access back off the exit', () async {
      final exit = _exitSession();
      final entry = _entrySession()
        ..failWith(
          'multihop.sh',
          const PatchFailure(PatchFailureReason.containerUnreachable),
        );

      await expectLater(
        enableChain(
          await _end(entry, entryServer),
          await _end(exit, exitServer),
          addresses: const ['10.8.1.2'],
          now: now,
        ),
        throwsA(isA<PatchFailure>()),
      );
      expect(_tableOf(exit), isEmpty);
    });

    test(
      'a second attempt after a break leaves one peer and one set of rules',
      () async {
        final exit = _exitSession();
        final broken = _entrySession()
          ..failWith(
            'multihop.sh',
            const PatchFailure(PatchFailureReason.containerUnreachable),
          );

        await expectLater(
          enableChain(
            await _end(broken, entryServer),
            await _end(exit, exitServer),
            addresses: const ['10.8.1.2'],
            now: now,
          ),
          throwsA(isA<PatchFailure>()),
        );

        final entry = _entrySession();
        final link = await enableChain(
          await _end(entry, entryServer),
          await _end(exit, exitServer),
          addresses: const ['10.8.1.2'],
          now: now,
        );

        expect(_tableOf(exit), hasLength(1));
        final config = exit.containerFiles['/opt/amnezia/awg/awg0.conf'] ?? '';
        expect('[Peer]'.allMatches(config), hasLength(1));
        final hook = entry.containerUploads
            .where((upload) => upload.path.endsWith('hop0.conf'))
            .length;
        expect(hook, 1);
        expect(link.addresses, const ['10.8.1.2']);
      },
    );
  });

  group('taking a chain down', () {
    test('the entry is cleared and the access on the exit goes', () async {
      final exit = _exitSession();
      final entry = _entrySession();
      final link = await enableChain(
        await _end(entry, entryServer),
        await _end(exit, exitServer),
        addresses: const ['10.8.1.2'],
        now: now,
      );

      final removal = await disableChain(
        await _end(entry, entryServer, patches: encodeMultihop(link)),
        await _end(exit, exitServer),
      );

      expect(removal, MultihopRemoval.done);
      expect(_tableOf(exit), isEmpty);
      expect(entry.scripts.join(), contains('awg-quick down'));
    });

    test(
      'an exit that cannot be reached leaves a warning, not a failure',
      () async {
        final exit = _exitSession();
        final entry = _entrySession();
        final link = await enableChain(
          await _end(entry, entryServer),
          await _end(exit, exitServer),
          addresses: const ['10.8.1.2'],
          now: now,
        );

        final removal = await disableChain(
          await _end(entry, entryServer, patches: encodeMultihop(link)),
          null,
        );

        expect(removal, MultihopRemoval.exitStillHoldsAccess);
        expect(
          entry.scripts.join(),
          contains('rm -rf /opt/amnezia/awg/multihop'),
        );
      },
    );
  });

  group('changing who goes through it', () {
    test('the link is left alone and the rules are written afresh', () async {
      final exit = _exitSession();
      final entry = _entrySession();
      final link = await enableChain(
        await _end(entry, entryServer),
        await _end(exit, exitServer),
        addresses: const ['10.8.1.2'],
        now: now,
      );

      final changed = await setChainScope(
        await _end(entry, entryServer, patches: encodeMultihop(link)),
        const ['10.8.1.2', '10.8.1.5'],
        stay: const ChainStay(subnets: ['192.0.2.0/24'], packedRanges: 'cA=='),
      );

      expect(changed.addresses, const ['10.8.1.2', '10.8.1.5']);
      expect(changed.stay.subnets, const ['192.0.2.0/24']);
      expect(changed.config, link.config);
      expect(changed.exitClientId, link.exitClientId);
      expect(_tableOf(exit), hasLength(1));
    });

    test('a container with no chain has nobody to add', () async {
      await expectLater(
        setChainScope(await _end(_entrySession(), entryServer), const [
          '10.8.1.2',
        ], stay: ChainStay.none),
        throwsA(
          isA<PatchFailure>().having(
            (failure) => failure.reason,
            'reason',
            PatchFailureReason.chainExitNotChosen,
          ),
        ),
      );
    });
  });

  group('asking both ends', () {
    test('an exit that no longer holds the access is told apart', () async {
      final exit = _exitSession();
      final entry = _entrySession();
      final link = await enableChain(
        await _end(entry, entryServer),
        await _end(exit, exitServer),
        addresses: const ['10.8.1.2'],
        now: now,
      );

      final present = await probeChain(
        await _end(entry, entryServer, patches: encodeMultihop(link)),
        await _end(exit, exitServer),
        now: now,
      );
      expect(present.exitHalf, MultihopExitHalf.present);

      await revokeClient(
        session: exit,
        container: DockerContainer.awg2,
        clientId: link.exitClientId,
      );
      final gone = await probeChain(
        await _end(entry, entryServer, patches: encodeMultihop(link)),
        await _end(exit, exitServer),
        now: now,
      );
      expect(gone.exitHalf, MultihopExitHalf.gone);
    });

    test('an exit nobody could ask is not an exit that answered', () async {
      final exit = _exitSession();
      final entry = _entrySession();
      final link = await enableChain(
        await _end(entry, entryServer),
        await _end(exit, exitServer),
        addresses: const ['10.8.1.2'],
        now: now,
      );

      final probe = await probeChain(
        await _end(entry, entryServer, patches: encodeMultihop(link)),
        null,
        now: now,
      );

      expect(probe.exitHalf, MultihopExitHalf.unknown);
      expect(probe.state, ServerPatchState.unknown);
      expect(probe.health, MultihopLinkHealth.down);
    });
  });
}
