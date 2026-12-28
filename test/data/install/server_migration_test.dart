import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/server_migration.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server_migration.dart';
import 'package:verqis_client/domain/service/service_container.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

/// `od -An -v -tx1` as the machine writes it.
String _od(List<int> bytes) {
  final lines = <String>[];
  for (var start = 0; start < bytes.length; start += 16) {
    final row = bytes.skip(start).take(16);
    lines.add(
      ' ${row.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(' ')}',
    );
  }
  return '${lines.join('\n')}\n';
}

const List<int> _archive = <int>[0x1f, 0x8b, 0x00, 0xff, 0x41, 0x42, 0x43];

void main() {
  late FakeSshSession session;

  setUp(() => session = FakeSshSession());

  group('which directories carry a server', () {
    test('a tunnel carries its whole protocol directory', () {
      expect(migratedPathOfContainer(DockerContainer.awg2), '/opt/amnezia/awg');
      expect(
        migratedPathOfContainer(DockerContainer.awgAlt),
        '/opt/amnezia/awg-alt',
      );
    });

    test('the Tor site carries its hidden service', () {
      expect(
        migratedPathOfService(ServiceContainer.torWebsite),
        '/var/lib/tor/hidden_service',
      );
    });

    test('TProxy carries its data, certificate included', () {
      expect(migratedPathOfService(ServiceContainer.tProxy), '/data');
    });

    test('AmneziaDNS carries the files the client writes, not the image', () {
      expect(
        migratedPathOfService(ServiceContainer.amneziaDns),
        AmneziaDns.dataDirectory,
      );
    });

    test('SFTP carries nothing', () {
      expect(migratedPathOfService(ServiceContainer.sftp), isNull);
    });
  });

  group('reading a server off its machine', () {
    setUp(() => session.answer('od -An -v -tx1', stdout: _od(_archive)));

    test('comes back as the bytes the machine wrote', () async {
      final captured = await captureContainer(
        session,
        'amnezia-awg2',
        '/opt/amnezia/awg',
      );

      final archive = (captured as Success<ContainerArchive>).value;
      expect(archive.containerName, 'amnezia-awg2');
      expect(archive.archive, Uint8List.fromList(_archive));
    });

    /// A host path makes `docker cp` extract rather than write a tar.
    test('asks docker for a tar on standard output', () async {
      await captureContainer(session, 'amnezia-awg2', '/opt/amnezia/awg');

      expect(
        session.commands.first,
        allOf(
          contains('docker cp'),
          contains("'amnezia-awg2:/opt/amnezia/awg/.'"),
          contains(' - >'),
        ),
      );
    });

    test('takes the archive off the machine afterwards', () async {
      await captureContainer(session, 'amnezia-awg2', '/opt/amnezia/awg');

      expect(session.commands.last, startsWith('rm -f /tmp/verqis-move-'));
    });

    test('a container that is not there fails without a snapshot', () async {
      session.answer(
        'docker cp',
        exitCode: 1,
        stderr: 'Error response from daemon: No such container: amnezia-awg2',
      );

      final captured = await captureContainer(
        session,
        'amnezia-awg2',
        '/opt/amnezia/awg',
      );

      expect(
        (captured as Failure<ContainerArchive>).failure,
        const ServerFailure(ServerFailureReason.containerMissing),
      );
    });

    test(
      'a directory missing from the container is not a missing container',
      () async {
        session.answer(
          'docker cp',
          exitCode: 1,
          stderr:
              'Error response from daemon: Could not find the file '
              '/opt/amnezia/awg/. in container amnezia-awg2',
        );

        final captured = await captureContainer(
          session,
          'amnezia-awg2',
          '/opt/amnezia/awg',
        );

        expect(
          (captured as Failure<ContainerArchive>).failure,
          const ServerFailure(ServerFailureReason.migrationCaptureFailed),
        );
      },
    );

    test('an archive past the limit is refused', () async {
      session.answer('wc -c', stdout: '${migrationArchiveLimit + 1}\n');

      final captured = await captureContainer(
        session,
        'amnezia-awg2',
        '/opt/amnezia/awg',
      );

      expect(
        (captured as Failure<ContainerArchive>).failure,
        const ServerFailure(ServerFailureReason.migrationArchiveTooLarge),
      );
    });

    /// The fake answers with the first matching pattern, hence a session of its own.
    test(
      'a dump that reads as nothing is a failure, not an empty server',
      () async {
        final quiet = FakeSshSession()..answer('od -An -v -tx1', stdout: '\n');

        final captured = await captureContainer(
          quiet,
          'amnezia-awg2',
          '/opt/amnezia/awg',
        );

        expect(
          (captured as Failure<ContainerArchive>).failure,
          const ServerFailure(ServerFailureReason.migrationCaptureFailed),
        );
      },
    );
  });

  group('reading the whole server', () {
    setUp(() => session.answer('od -An -v -tx1', stdout: _od(_archive)));

    test('carries one archive per container that has one', () async {
      final captured = await captureServer(session, const {
        'amnezia-awg2': '/opt/amnezia/awg',
      }, now: () => DateTime.utc(2026, 9, 6));

      final snapshot = (captured as Success<ServerSnapshot>).value;
      expect(snapshot.containers, hasLength(1));
      expect(snapshot.archiveOf('amnezia-awg2'), isNotNull);
      expect(snapshot.takenAt, DateTime.utc(2026, 9, 6));
    });

    test('one container that cannot be read stops the move', () async {
      session.answer('amnezia-xray', exitCode: 1);

      final captured = await captureServer(session, const {
        'amnezia-awg2': '/opt/amnezia/awg',
        'amnezia-xray': '/opt/amnezia/xray',
      });

      expect(captured, isA<Failure<ServerSnapshot>>());
    });
  });

  group('putting a server back', () {
    test('uploads the archive and hands it to docker', () async {
      final result = await restoreContainer(
        session,
        ContainerArchive(
          containerName: 'amnezia-awg2',
          archive: Uint8List.fromList(_archive),
        ),
        into: '/opt/amnezia/awg',
      );

      expect(result, isA<Success<void>>());
      expect(session.uploadedFiles.values.single, _archive);
      expect(
        session.commands.first,
        allOf(
          contains('docker cp - '),
          contains("'amnezia-awg2:/opt/amnezia/awg'"),
          contains(' < /tmp/verqis-move-'),
        ),
      );
    });

    /// `awg-quick` reads its config once, at start.
    test('restarts the container after the config is in', () async {
      await restoreContainer(
        session,
        ContainerArchive(
          containerName: 'amnezia-awg2',
          archive: Uint8List.fromList(_archive),
        ),
        into: '/opt/amnezia/awg',
      );

      final restart = session.commands.indexWhere(
        (command) => command.contains('docker restart'),
      );
      final copy = session.commands.indexWhere(
        (command) => command.contains('docker cp - '),
      );
      expect(copy, lessThan(restart));
    });

    test('a machine that refuses the archive says so', () async {
      session.answer('docker cp - ', exitCode: 1);

      final result = await restoreContainer(
        session,
        ContainerArchive(
          containerName: 'amnezia-awg2',
          archive: Uint8List.fromList(_archive),
        ),
        into: '/opt/amnezia/awg',
      );

      expect(
        (result as Failure<void>).failure,
        const ServerFailure(ServerFailureReason.migrationRestoreFailed),
      );
    });
  });

  group('the port an archive came back with', () {
    test('XRay moves the inbound on it, not another entrance', () async {
      session.containerFiles['/opt/amnezia/xray/server.json'] = jsonEncode({
        'inbounds': [
          {'port': 443, 'protocol': 'vless'},
          {'port': 8443, 'protocol': 'masque'},
        ],
      });

      final result = await movePortInContainer(
        session,
        DockerContainer.xray,
        from: 443,
        to: 2053,
      );

      expect(result, isA<Success<void>>());
      final inbounds =
          (jsonDecode(session.containerFiles['/opt/amnezia/xray/server.json']!)
                  as Map<String, Object?>)['inbounds']!
              as List;
      expect(
        [for (final inbound in inbounds) (inbound as Map)['port']],
        [2053, 8443],
      );
      expect(
        session.commands.last,
        contains('docker restart'),
        reason: 'the core reads its config once, at start',
      );
    });
  });

  group('leaving the old machine behind', () {
    test('stops the containers and removes nothing', () async {
      final result = await retireServer(session, const [
        'amnezia-awg2',
        'amnezia-dns',
      ]);

      expect(result, isA<Success<void>>());
      expect(session.commands, hasLength(2));
      expect(
        session.commands.every((command) => command.contains('stop')),
        isTrue,
      );
      expect(
        session.commands.any((command) => command.contains('rm')),
        isFalse,
      );
    });

    test('a container that will not stop is reported', () async {
      session.answer('amnezia-dns', exitCode: 1);

      expect(
        await retireServer(session, const ['amnezia-awg2', 'amnezia-dns']),
        isA<Failure<void>>(),
      );
    });
  });
}
