import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/device_directory.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import '../config/config_fixtures.dart';
import '../ssh/fake_ssh_session.dart';

const String _laptop = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _phone = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';

String _table(List<(String, String)> clients) => jsonEncode([
  for (final (clientId, name) in clients)
    {
      'clientId': clientId,
      'userData': {'clientName': name},
    },
]);

Server _server() {
  final json = amneziaServerJson();
  json['userName'] = 'root';
  json['password'] = 'secret';
  return decodeServer(id: 'server-1', json: json);
}

void main() {
  late FakeSshSession session;
  late Server server;

  void seed(List<(String, String)> clients, {bool resolver = true}) {
    session.containerFiles[clientsTablePath(DockerContainer.awg2)] = _table(
      clients,
    );
    session.answer(
      'docker ps -a',
      stdout: resolver ? 'amnezia-awg\namnezia-dns\n' : 'amnezia-awg\n',
    );
    session.answer(
      'show all',
      stdout:
          'peer: $_laptop\n'
          '  allowed ips: 10.8.1.2/32\n'
          'peer: $_phone\n'
          '  allowed ips: 10.8.1.3/32\n',
    );
  }

  String? devices() => session.containerFiles[AmneziaDns.devicesFile];

  setUp(() {
    session = FakeSshSession();
    session.containerFiles[AmneziaDns.forwardFile] =
        '${AmneziaDns.edeLine}\n${AmneziaDns.includeLine}\n'
        '${AmneziaDns.forwardIncludeLine}\n';
    server = _server();
  });

  group('telling the resolver about the devices', () {
    test('an issued access answers to its name', () async {
      seed([(_laptop, 'Ноутбук'), (_phone, 'NAS')]);

      expect(await syncDeviceNames(session: session, server: server), isTrue);
      expect(devices(), contains('local-zone: "internal." static'));
      expect(devices(), contains('A 10.8.1.3"'));
      expect(devices(), contains('nas.internal. A 10.8.1.3'));
    });

    test('a name chosen for the tunnel is the only one written', () async {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = jsonEncode([
        {
          'clientId': _laptop,
          'userData': {
            'clientName': 'Ноутбук (Win11)',
            'deviceName': 'notebook',
          },
        },
      ]);
      session.answer('docker ps -a', stdout: 'amnezia-awg\namnezia-dns\n');
      session.answer(
        'show all',
        stdout: 'peer: $_laptop\n  allowed ips: 10.8.1.2/32\n',
      );

      await syncDeviceNames(session: session, server: server);

      expect(devices(), contains('notebook.internal. A 10.8.1.2'));
      expect(devices(), isNot(contains('xn--')));
      expect(devices(), isNot(contains('noutbuk-win11')));
    });

    test('a name outside latin is written twice, once in latin', () async {
      seed([(_laptop, 'Ноутбук')]);

      await syncDeviceNames(session: session, server: server);

      expect(devices(), contains('noutbuk.internal. A 10.8.1.2'));
      expect(devices(), contains('xn--'));
    });

    test('a renamed access is written under the new name', () async {
      seed([(_laptop, 'NAS')]);
      await syncDeviceNames(session: session, server: server);

      await renameClient(
        session: session,
        container: DockerContainer.awg2,
        clientId: _laptop,
        name: 'Хранилище',
      );
      await syncDeviceNames(session: session, server: server);

      expect(devices(), isNot(contains('nas.internal')));
      expect(devices(), contains('xn--'));
    });

    test('a revoked access leaves no name behind', () async {
      seed([(_laptop, 'NAS'), (_phone, 'Ноутбук')]);
      await syncDeviceNames(session: session, server: server);

      session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          '[Interface]\nPrivateKey = server\n\n'
          '[Peer]\nPublicKey = $_laptop\nAllowedIPs = 10.8.1.2/32\n';
      await revokeClient(
        session: session,
        container: DockerContainer.awg2,
        clientId: _laptop,
      );
      await syncDeviceNames(session: session, server: server);

      expect(devices(), isNot(contains('nas.internal')));
    });

    test('two accesses of one name leave both out', () async {
      seed([(_laptop, 'Home NAS'), (_phone, 'home  nas')]);

      await syncDeviceNames(session: session, server: server);

      expect(devices(), isNot(contains('local-data')));
    });

    test('a server without the resolver is left alone', () async {
      seed([(_laptop, 'NAS')], resolver: false);

      expect(await syncDeviceNames(session: session, server: server), isFalse);
      expect(devices(), isNull);
    });

    test('an unchanged zone does not restart the resolver', () async {
      seed([(_laptop, 'NAS')]);
      await syncDeviceNames(session: session, server: server);
      final restarts = session.commands
          .where((command) => command.contains('restart amnezia-dns'))
          .length;

      await syncDeviceNames(session: session, server: server);

      expect(
        session.commands
            .where((command) => command.contains('restart amnezia-dns'))
            .length,
        restarts,
      );
    });
  });

  group('a zone worked out from accesses changed since', () {
    test('is worked out again from a fresh read', () async {
      seed([(_laptop, 'NAS')]);
      session.answerEach('sudo flock', [
        'verqis_dns=changed\n',
        'verqis_dns=written\n',
      ]);

      await syncDeviceNames(session: session, server: server);

      expect(devices(), contains('nas.internal. A 10.8.1.2'));
      expect(
        session.commands.where((command) => command.endsWith('| cksum')),
        hasLength(2),
      );
    });

    test('is compared under the lock with what was read before', () async {
      seed([(_laptop, 'NAS')]);
      session.answer(RegExp(r'\| cksum$'), stdout: '1234 567\n');

      await syncDeviceNames(session: session, server: server);

      final written = session.commands.singleWhere(
        (command) => command.startsWith('sudo flock'),
      );
      expect(written, contains(clientsTablePath(DockerContainer.awg2)));
      expect(written, contains('1234 567'));
    });

    test('that keeps changing is a failure', () async {
      seed([(_laptop, 'NAS')]);
      session.answer('sudo flock', stdout: 'verqis_dns=changed\n');

      await expectLater(
        syncDeviceNames(session: session, server: server),
        throwsA(const ServerFailure(ServerFailureReason.changedElsewhere)),
      );
      expect(devices(), isNull);
    });
  });

  group('which containers carry devices', () {
    test('the wireguard family does', () {
      expect(deviceContainersOf(server).single.containerName, 'amnezia-awg');
    });

    test('xray does not', () {
      final xray = decodeServer(id: 'server-2', json: xrayServerJson());

      expect(deviceContainersOf(xray), isEmpty);
    });
  });
}
