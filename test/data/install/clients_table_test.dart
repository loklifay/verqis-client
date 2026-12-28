import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/ip/subnet.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/access_limit.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _peerKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _otherKey = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';

/// An access the table remembers and the container no longer has.
const String _goneKey = 'MnBvCxZ2AsDfGhJkLpOiUyTrEwQ123456789MnBvC=';

const String _wgConfig =
    '''
[Interface]
PrivateKey = server
ListenPort = 55424

[Peer]
PublicKey = $_peerKey
AllowedIPs = 10.8.1.2/32

[Peer]
PublicKey = $_otherKey
AllowedIPs = 10.8.1.3/32
''';

String _xrayConfig({String defaultUuid = 'default-uuid'}) => jsonEncode({
  'inbounds': [
    {
      'port': 443,
      'protocol': 'vless',
      'settings': {
        'clients': [
          {'id': defaultUuid, 'flow': 'xtls-rprx-vision'},
          {'id': 'issued-uuid', 'flow': 'xtls-rprx-vision'},
        ],
      },
    },
  ],
  'outbounds': <Object?>[],
});

const String _containerKey = 'Y29udGFpbmVyIHByZXNoYXJlZCBrZXkgMDAwMDAwMDA=';
const String _ownKey = 'b3duIHByZXNoYXJlZCBrZXkgb2YgdGhlIGFjY2VzczA=';

const String _keyedConfig =
    '''
[Interface]
PrivateKey = server
ListenPort = 55424

[Peer]
PublicKey = $_peerKey
PresharedKey = $_containerKey
AllowedIPs = 10.8.1.2/32

[Peer]
PublicKey = $_otherKey
PresharedKey = $_ownKey
AllowedIPs = 10.8.1.3/32
''';

/// The clock the reading is given. Deadlines are absolute.
final DateTime _now = DateTime.utc(2026, 9, 3, 12);

void main() {
  late FakeSshSession session;

  setUp(() => session = FakeSshSession());

  group('the table file', () {
    test('the array form reads back with names and dates', () {
      final clients = parseClientsTable(
        jsonEncode([
          {
            'clientId': _peerKey,
            'userData': {'clientName': 'Ноутбук', 'creationDate': '2026-08-23'},
          },
        ]),
      );

      expect(clients.single.name, 'Ноутбук');
      expect(clients.single.creationDate, '2026-08-23');
    });

    test('the object form of older builds still reads', () {
      final clients = parseClientsTable(
        jsonEncode({
          _peerKey: {'clientName': 'Phone'},
        }),
      );

      expect(clients.single.clientId, _peerKey);
      expect(clients.single.name, 'Phone');
    });

    test('an empty or broken file is an empty list, not an error', () {
      expect(parseClientsTable(''), isEmpty);
      expect(parseClientsTable('not json at all'), isEmpty);
      expect(parseClientsTable('42'), isEmpty);
    });

    test('what is written reads back', () {
      const client = ServerClient(
        clientId: _peerKey,
        name: 'Ноутбук',
        creationDate: '2026-08-23',
        deviceName: 'notebook',
      );

      final read = parseClientsTable(encodeClientsTable([client])).single;

      expect(read.name, 'Ноутбук');
      expect(read.deviceName, 'notebook');
    });

    test('the mark of an access is a field of the table like the rest', () {
      final written = encodeClientsTable([
        const ServerClient(
          clientId: _peerKey,
          name: 'Ноутбук',
          icon: SymbolIcon(IconSymbol.work),
        ),
      ]);

      expect(parseClientsTable(written).single.icon, isA<SymbolIcon>());
      expect(written, contains('"icon":"work"'));
    });

    test('an unknown mark reads back as none at all', () {
      final clients = parseClientsTable(
        jsonEncode([
          {
            'clientId': _peerKey,
            'userData': {'clientName': 'Ноутбук', 'icon': 'teleporter'},
          },
        ]),
      );

      expect(clients.single.icon, isNull);
    });

    test('the fields of another client survive an edit made here', () {
      final clients = parseClientsTable(
        jsonEncode([
          {
            'clientId': _peerKey,
            'userData': {
              'clientName': 'Ноутбук',
              'latestHandshake': '1 minute, 20 seconds ago',
              'dataReceived': '1.20 MiB',
            },
          },
        ]),
      );

      final written = encodeClientsTable([
        clients.single.copyWith(name: 'NAS'),
      ]);

      expect(written, contains('1 minute, 20 seconds ago'));
      expect(written, contains('1.20 MiB'));
      expect(written, contains('NAS'));
    });
  });

  group('reading the accesses of a container', () {
    test('an empty table is rebuilt from the peers of the container', () async {
      session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          _wgConfig;

      final clients = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );

      expect(clients.map((client) => client.clientId), [_peerKey, _otherKey]);
      expect(clients.first.name, 'Client 1');
      expect(
        session.containerUploads.single.path,
        clientsTablePath(DockerContainer.awg2),
      );
    });

    test('an unreadable table is set aside rather than lost', () async {
      final table = clientsTablePath(DockerContainer.awg2);
      session.containerFiles[table] = '[{"clientId": "cut off';
      session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          _wgConfig;

      final clients = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );

      expect(clients, hasLength(2));
      expect(
        session.commands,
        contains(
          predicate<String>(
            (command) => command.contains(
              'cp -n $table ${unreadableClientsTablePath(DockerContainer.awg2)}',
            ),
          ),
        ),
      );
    });

    test('the container of the older awg shares its directory', () {
      expect(
        clientsTablePath(DockerContainer.awg2),
        clientsTablePath(DockerContainer.awg),
      );
      expect(clientsTablePath(DockerContainer.awg2), contains('/awg/'));
    });

    test('the uuid the container made for itself is an access too', () async {
      // The install issues the first access with exactly this config.
      session.containerFiles[xrayContainerPaths.config] = _xrayConfig();
      session.containerFiles[xrayContainerPaths.uuid] = 'default-uuid\n';

      final clients = await readClients(
        session: session,
        container: DockerContainer.xray,
        now: _now,
      );

      expect(clients.map((client) => client.clientId), [
        'default-uuid',
        'issued-uuid',
      ]);
    });

    test('a row whose peer the container no longer has is dropped', () async {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = jsonEncode([
        {
          'clientId': _peerKey,
          'userData': {'clientName': 'Ноутбук'},
        },
        {
          'clientId': _goneKey,
          'userData': {'clientName': 'Отозван мимо приложения'},
        },
      ]);
      session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          _wgConfig;

      final clients = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );

      expect(clients.map((client) => client.clientId), [_peerKey, _otherKey]);
      expect(
        session.containerUploads.single.path,
        clientsTablePath(DockerContainer.awg2),
      );
    });

    test('a container that says nothing leaves the table alone', () async {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = jsonEncode([
        {
          'clientId': _peerKey,
          'userData': {'clientName': 'Ноутбук'},
        },
      ]);

      final clients = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );

      expect(clients.single.name, 'Ноутбук');
      expect(session.containerUploads, isEmpty);
    });

    test(
      'a stored name is kept and a peer nobody wrote down is adopted',
      () async {
        session.containerFiles[clientsTablePath(
          DockerContainer.awg2,
        )] = jsonEncode([
          {
            'clientId': _peerKey,
            'userData': {'clientName': 'Ноутбук'},
          },
        ]);
        session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
            _wgConfig;

        final clients = await readClients(
          session: session,
          container: DockerContainer.awg2,
          now: _now,
        );

        expect(clients.map((client) => client.clientId), [_peerKey, _otherKey]);
        expect(clients.first.name, 'Ноутбук');
        expect(clients.last.name, 'Client 2');
        expect(
          session.containerUploads.single.path,
          clientsTablePath(DockerContainer.awg2),
        );
      },
    );

    test('a table that already knows every peer is not rewritten', () async {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = jsonEncode([
        {
          'clientId': _peerKey,
          'userData': {'clientName': 'Ноутбук'},
        },
        {
          'clientId': _otherKey,
          'userData': {'clientName': 'Телефон'},
        },
      ]);
      session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          _wgConfig;

      final clients = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );

      expect(clients.map((client) => client.name), ['Ноутбук', 'Телефон']);
      expect(session.containerUploads, isEmpty);
    });

    test('the transfer of a peer reaches its row', () async {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = jsonEncode([
        {
          'clientId': _peerKey,
          'userData': {'clientName': 'Ноутбук'},
        },
      ]);
      session.answer(
        'show all',
        stdout:
            'peer: $_peerKey\n'
            '  endpoint: 203.0.113.9:12345\n'
            '  allowed ips: 10.8.1.2/32\n'
            '  latest handshake: 1 minute, 20 seconds ago\n'
            '  transfer: 1.20 MiB received, 350.00 KiB sent\n',
      );

      final clients = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );

      expect(
        clients.single.handshakeAge,
        const Duration(minutes: 1, seconds: 20),
      );
      expect(clients.single.dataReceived, '350.00 KiB');
      expect(clients.single.dataSent, '1.20 MiB');
      expect(clients.single.allowedIps, '10.8.1.2/32');
      expect(clients.single.addresses, ['10.8.1.2']);
    });

    test('a transfer that is not two halves is left out', () {
      final parsed = parseWgShow(
        'peer: $_peerKey\n'
        '  transfer: 0 B received\n',
      );

      expect(parsed[_peerKey]?.dataReceived, isNull);
      expect(parsed[_peerKey]?.dataSent, isNull);
    });

    test('a peer missing a field does not shift the others', () {
      final parsed = parseWgShow(
        'peer: $_peerKey\n'
        '  allowed ips: 10.8.1.2/32\n'
        'peer: $_otherKey\n'
        '  latest handshake: 5 seconds ago\n'
        '  allowed ips: 10.8.1.3/32\n',
      );

      expect(parsed[_peerKey]?.handshakeAge, isNull);
      expect(parsed[_otherKey]?.handshakeAge, const Duration(seconds: 5));
      expect(parsed[_otherKey]?.allowedIps, '10.8.1.3/32');
    });

    test('a handshake with no unit in it is a fresh one', () {
      final parsed = parseWgShow(
        'peer: $_peerKey\n'
        '  latest handshake: Now\n',
      );

      expect(parsed[_peerKey]?.handshakeAge, Duration.zero);
    });

    test('a day and an hour add up', () {
      expect(
        parseHandshakeAge('1 day, 2 hours, 3 minutes, 4 seconds ago'),
        const Duration(days: 1, hours: 2, minutes: 3, seconds: 4),
      );
    });

    test('both families of the allowed ips become addresses', () {
      final parsed = parseWgShow(
        'peer: $_peerKey\n'
        '  allowed ips: 10.8.1.2/32, fd00::2/128\n',
      );

      expect(parsed[_peerKey]?.addresses, ['10.8.1.2', 'fd00::2']);
    });

    test('an ephemeral peer is folded into the access it stands in for', () {
      const ephemeral = 'EPHEMERALKEY0000000000000000000000000000000=';
      final parsed = parseRuntime(
        'peer: $_peerKey\n'
        '  allowed ips: (none)\n'
        '  latest handshake: 3 minutes ago\n'
        '  transfer: 1.00 KiB received, 2.00 KiB sent\n'
        'peer: $ephemeral\n'
        '  allowed ips: 10.8.1.2/32\n'
        '  latest handshake: 4 seconds ago\n'
        '  transfer: 1.00 MiB received, 3.00 MiB sent\n'
        '@@pqpsk-ledger\n'
        'ephemeral $ephemeral $_peerKey\n'
        'retired $_peerKey 1024 1024\n'
        '@@pqpsk-transfer\n'
        'awg0\t$_peerKey\t1024\t2048\n'
        'awg0\t$ephemeral\t1048576\t3145728\n',
      );

      expect(parsed.keys, [_peerKey]);
      final row = parsed[_peerKey];
      expect(row?.handshakeAge, const Duration(seconds: 4));
      expect(row?.allowedIps, '10.8.1.2/32');
      expect(row?.dataReceived, '3.00 MiB');
      expect(row?.dataSent, '1.00 MiB');
    });

    test('a server without the peer reads as before', () {
      final parsed = parseRuntime(
        'peer: $_peerKey\n'
        '  transfer: 1.00 KiB received, 2.00 KiB sent\n',
      );

      expect(parsed[_peerKey]?.dataReceived, '2.00 KiB');
    });

    test('bytes read the way wg prints them', () {
      expect(formatWireGuardBytes(512), '512 B');
      expect(formatWireGuardBytes(1536), '1.50 KiB');
      expect(formatWireGuardBytes(5 * 1024 * 1024 * 1024), '5.00 GiB');
    });
  });

  group('marking', () {
    test('the mark is written without touching the names', () async {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = jsonEncode([
        {
          'clientId': _peerKey,
          'userData': {'clientName': 'Ноутбук', 'deviceName': 'notebook'},
        },
      ]);

      final clients = await setClientIcon(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        icon: const SymbolIcon(IconSymbol.work),
      );

      expect(clients.single.icon, const SymbolIcon(IconSymbol.work));
      expect(clients.single.name, 'Ноутбук');
      expect(clients.single.deviceName, 'notebook');
    });
  });

  group('renaming', () {
    Future<List<ServerClient>> rename({String? deviceName}) {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = jsonEncode([
        {
          'clientId': _peerKey,
          'userData': {'clientName': 'Ноутбук', 'deviceName': 'notebook'},
        },
      ]);
      return renameClient(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        name: 'Ноутбук (Win11)',
        deviceName: deviceName,
      );
    }

    test(
      'a name given for the tunnel replaces the one that was there',
      () async {
        expect(
          (await rename(deviceName: 'laptop')).single.deviceName,
          'laptop',
        );
      },
    );

    test('a name not given is one taken away', () async {
      final clients = await rename();

      expect(clients.single.deviceName, isNull);
      expect(clients.single.name, 'Ноутбук (Win11)');
    });
  });

  group('issuing and revoking', () {
    test('a nameless access gets a number', () async {
      final clients = await appendClient(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        name: '',
        now: DateTime.utc(2026, 8, 23),
      );

      expect(clients.single.name, 'Client 1');
      expect(clients.single.creationDate, startsWith('2026-08-23'));
    });

    test('the same id twice replaces rather than duplicates', () async {
      await appendClient(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        name: 'First',
        now: DateTime.utc(2026, 8, 23),
      );
      final clients = await appendClient(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        name: 'Second',
        now: DateTime.utc(2026, 8, 24),
      );

      expect(clients, hasLength(1));
      expect(clients.single.name, 'Second');
    });

    test('revoking a peer edits the config and syncs the interface', () async {
      final paths = containerPathsOf(DockerContainer.awg2);
      session.containerFiles[paths.config] = _wgConfig;
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = jsonEncode([
        {
          'clientId': _peerKey,
          'userData': {'clientName': 'Ноутбук'},
        },
      ]);

      final clients = await revokeClient(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
      );

      expect(clients, isEmpty);
      expect(session.containerFiles[paths.config], isNot(contains(_peerKey)));
      expect(session.containerFiles[paths.config], contains(_otherKey));
      expect(session.containerFiles[paths.config], contains('[Interface]'));
      expect(session.commands.last, contains('awg syncconf awg0'));
    });

    test('a peer the server let go meanwhile stays out of it', () async {
      final paths = containerPathsOf(DockerContainer.awg2);
      session
        ..containerFiles[paths.config] = _wgConfig
        ..configEditsElsewhere.add(
          (config) => commentPeerSection(config, _otherKey),
        );

      await revokeClient(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
      );

      expect(
        session.containerFiles[paths.config],
        removePeerSections(commentPeerSection(_wgConfig, _otherKey), {
          _peerKey,
        }),
      );
    });

    test('a config that never stands still is refused as changed', () async {
      final paths = containerPathsOf(DockerContainer.awg2);
      session
        ..containerFiles[paths.config] = _wgConfig
        ..configEditsElsewhere.addAll([
          for (var edit = 0; edit < 5; edit++) (config) => '$config# $edit\n',
        ]);

      await expectLater(
        revokeClient(
          session: session,
          container: DockerContainer.awg2,
          clientId: _peerKey,
        ),
        throwsA(
          isA<ServerFailure>().having(
            (failure) => failure.reason,
            'reason',
            ServerFailureReason.changedElsewhere,
          ),
        ),
      );
      expect(session.containerFiles[paths.config], contains(_peerKey));
      expect(session.commands, isNot(contains(contains('syncconf'))));
    });

    test('a config read only in part is never written back', () async {
      final paths = containerPathsOf(DockerContainer.awg2);
      session
        ..containerFiles[paths.config] = ''
        ..answer(RegExp(r'\{ sha256sum'), stdout: '${'a' * 64}\n');

      await expectLater(
        revokeClient(
          session: session,
          container: DockerContainer.awg2,
          clientId: _peerKey,
        ),
        throwsA(isA<ServerFailure>()),
      );
      expect(session.containerUploads, isEmpty);
    });

    test('revoking an XRay client rewrites the config and restarts', () async {
      session.containerFiles[xrayContainerPaths.config] = _xrayConfig();
      session.containerFiles[clientsTablePath(
        DockerContainer.xray,
      )] = jsonEncode([
        {
          'clientId': 'issued-uuid',
          'userData': {'clientName': 'Phone'},
        },
      ]);

      final clients = await revokeClient(
        session: session,
        container: DockerContainer.xray,
        clientId: 'issued-uuid',
      );

      expect(clients, isEmpty);
      final written = session.containerFiles[xrayContainerPaths.config]!;
      expect(written, isNot(contains('issued-uuid')));
      expect(written, contains('default-uuid'));
      expect(
        session.detachedScripts.last,
        contains('docker restart amnezia-xray'),
      );
    });

    test('a peer section is removed without touching the rest', () {
      final trimmed = removePeerSections(_wgConfig, {_peerKey});

      expect(trimmed, isNot(contains(_peerKey)));
      expect(trimmed, contains('ListenPort = 55424'));
      expect('[Peer]'.allMatches(trimmed).length, 1);
    });

    test('several peers go at once, held ones too, and the rest stays byte for '
        'byte', () {
      const kept = '[Peer]\r\n# $_goneKey-like\r\n\tPublicKey = kept';
      final config =
          '\n# by hand\n${commentPeerSection(_wgConfig, _otherKey)}\n$kept';

      expect(
        removePeerSections(config, {_peerKey, _otherKey, 'nowhere'}),
        '\n# by hand\n[Interface]\nPrivateKey = server\nListenPort = 55424\n\n'
        '$kept',
      );
      expect(removePeerSections(config, {'nowhere'}), config);
      expect(removePeerSections(config, const {}), config);
    });

    test('a config that is not an XRay server is left alone', () {
      expect(removeXrayClients('not json', {'id'}), isNull);
      expect(removeXrayClients('{"inbounds": []}', {'id'}), isNull);
    });
  });

  group('a deadline', () {
    test(
      'it rides in userData, beside the name and whatever else is there',
      () {
        final table = encodeClientsTable([
          ServerClient(
            clientId: _peerKey,
            name: 'Ноутбук',
            expiresAt: DateTime.utc(2026, 9, 10, 23, 59),
            raw: const {'lastHandshake': '2026-09-01'},
          ),
        ]);

        expect(table, contains('2026-09-10T23:59:00.000Z'));
        final read = parseClientsTable(table).single;
        expect(read.expiresAt, DateTime.utc(2026, 9, 10, 23, 59));
        expect(read.raw['lastHandshake'], '2026-09-01');
      },
    );

    test('an access without one says so rather than guessing a date', () {
      final read = parseClientsTable(
        encodeClientsTable([
          const ServerClient(clientId: _peerKey, name: 'Ноутбук'),
        ]),
      ).single;

      expect(read.expiresAt, isNull);
      expect(read.hasExpired(_now), isFalse);
    });

    test('writing one and taking it away are the same write', () async {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable([
        const ServerClient(clientId: _peerKey, name: 'Ноутбук'),
      ]);

      final given = await setClientExpiry(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        expiresAt: DateTime.utc(2026, 9, 10, 23, 59),
      );
      expect(given.single.expiresAt, DateTime.utc(2026, 9, 10, 23, 59));

      final cleared = await setClientExpiry(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        expiresAt: null,
      );
      expect(cleared.single.expiresAt, isNull);
      expect(cleared.single.name, 'Ноутбук');
    });
  });

  group('a limit', () {
    test('it rides in userData, beside the deadline and whatever else', () {
      final table = encodeClientsTable([
        ServerClient(
          clientId: _peerKey,
          name: 'Ноутбук',
          expiresAt: DateTime.utc(2026, 9, 10, 23, 59),
          limit: const AccessLimit(
            quotaBytes: 53687091200,
            period: QuotaPeriod.day,
            rateKbits: 20000,
          ),
          raw: const {'lastHandshake': '2026-09-01'},
        ),
      ]);

      expect(table, contains('53687091200'));
      final read = parseClientsTable(table).single;
      expect(read.limit?.quotaBytes, 53687091200);
      expect(read.limit?.period, QuotaPeriod.day);
      expect(read.limit?.rateKbits, 20000);
      expect(read.expiresAt, DateTime.utc(2026, 9, 10, 23, 59));
      expect(read.raw['lastHandshake'], '2026-09-01');
    });

    test('an access without one says so rather than guessing a ceiling', () {
      final read = parseClientsTable(
        encodeClientsTable([
          const ServerClient(clientId: _peerKey, name: 'Ноутбук'),
        ]),
      ).single;

      expect(read.limit, isNull);
    });

    test('half a limit is half a limit and not a whole one', () {
      final read = parseClientsTable(
        encodeClientsTable([
          const ServerClient(
            clientId: _peerKey,
            name: 'Ноутбук',
            limit: AccessLimit(rateKbits: 5000),
          ),
        ]),
      ).single;

      expect(read.limit?.rateKbits, 5000);
      expect(read.limit?.quotaBytes, isNull);
    });

    test('writing one and taking it away are the same write', () async {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable([
        const ServerClient(clientId: _peerKey, name: 'Ноутбук'),
      ]);

      final given = await changeClientLimit(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        change: (held) => held.copyWith(quotaBytes: 1024, rateKbits: 1000),
      );
      expect(given.single.limit?.quotaBytes, 1024);

      final cleared = await changeClientLimit(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        change: (held) => held.copyWith(clearQuota: true, clearRate: true),
      );
      expect(cleared.single.limit, isNull);
      expect(cleared.single.name, 'Ноутбук');
    });

    test('a limit that limits nothing is no limit at all', () async {
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable([
        const ServerClient(
          clientId: _peerKey,
          name: 'Ноутбук',
          limit: AccessLimit(quotaBytes: 1024),
        ),
      ]);

      final written = await changeClientLimit(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        change: (_) => const AccessLimit(period: QuotaPeriod.day),
      );

      expect(written.single.limit, isNull);
    });
  });

  group('a peer whose day has come', () {
    test('its block is commented rather than deleted', () {
      final expired = commentPeerSection(_wgConfig, _peerKey);

      expect(expired, contains('#[Peer]'));
      expect(expired, contains('#PublicKey = $_peerKey'));
      expect(expired, contains('\n[Peer]\nPublicKey = $_otherKey'));
      expect(expired, contains('ListenPort = 55424'));
    });

    test('its address stays taken while it is out', () {
      // Both clients read addresses with a pattern a leading `#` does not stop.
      final expired = commentPeerSection(_wgConfig, _peerKey);

      expect(parseAllowedIps(expired), ['10.8.1.2', '10.8.1.3']);
    });

    test('its address is read off the block that is out', () {
      final expired = commentPeerSection(_wgConfig, _peerKey);

      expect(peerAddressesIn(expired, {_peerKey}), {'10.8.1.2'});
      expect(peerAddressesIn(expired, const {}), isEmpty);
    });

    test('putting it back gives the file it came from', () {
      final expired = commentPeerSection(_wgConfig, _peerKey);

      expect(restorePeerSection(expired, _peerKey), _wgConfig);
    });

    test('commenting it twice is commenting it once', () {
      final once = commentPeerSection(_wgConfig, _peerKey);

      expect(commentPeerSection(once, _peerKey), once);
    });

    test('revoking it takes the commented block with it', () {
      final expired = commentPeerSection(_wgConfig, _peerKey);
      final revoked = removePeerSections(expired, {_peerKey});

      expect(revoked, isNot(contains(_peerKey)));
      expect(revoked, contains(_otherKey));
      expect(revoked, contains('ListenPort = 55424'));
    });

    test(
      'the container answers for it as an access it holds but does not let in',
      () {
        final peers = wireGuardPeersIn(commentPeerSection(_wgConfig, _peerKey));

        expect(peers.dormant, {_peerKey});
        expect(peers.live.map((client) => client.clientId), [_otherKey]);
      },
    );
  });

  group('reading the accesses of a container with deadlines', () {
    ServerClient dated(DateTime? deadline) =>
        ServerClient(clientId: _peerKey, name: 'Ноутбук', expiresAt: deadline);

    test('a row the sweeping put out stays, and says it is out', () async {
      session.containerFiles[containerPathsOf(DockerContainer.awg2)
          .config] = commentPeerSection(
        _wgConfig,
        _peerKey,
      );
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable([
        dated(DateTime.utc(2026, 9, 1)),
        const ServerClient(clientId: _otherKey, name: 'Телефон'),
      ]);

      final clients = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );

      expect(clients.map((client) => client.clientId), [_peerKey, _otherKey]);
      expect(clients.first.sweptOff, isTrue);
      expect(clients.last.sweptOff, isFalse);
    });

    test(
      'a day that has passed with the peer still live is told apart',
      () async {
        session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
            _wgConfig;
        session.containerFiles[clientsTablePath(DockerContainer.awg2)] =
            encodeClientsTable([dated(DateTime.utc(2026, 9, 1))]);

        final clients = await readClients(
          session: session,
          container: DockerContainer.awg2,
          now: _now,
        );

        expect(clients.first.hasExpired(_now), isTrue);
        expect(clients.first.sweptOff, isFalse);
      },
    );

    test('an XRay client the sweeping removed keeps its row', () async {
      session.containerFiles[xrayContainerPaths.config] = _xrayConfig();
      session.containerFiles[clientsTablePath(
        DockerContainer.xray,
      )] = encodeClientsTable([
        ServerClient(
          clientId: 'swept-uuid',
          name: 'На выходные',
          expiresAt: DateTime.utc(2026, 9, 1),
        ),
      ]);

      final clients = await readClients(
        session: session,
        container: DockerContainer.xray,
        now: _now,
      );

      expect(clients.first.clientId, 'swept-uuid');
      expect(clients.first.sweptOff, isTrue);
    });
  });

  group('putting an access back', () {
    test(
      'the peer of the WireGuard family is uncommented and reloaded',
      () async {
        session.containerFiles[containerPathsOf(DockerContainer.awg2)
            .config] = commentPeerSection(
          _wgConfig,
          _peerKey,
        );

        await restoreClient(
          session: session,
          container: DockerContainer.awg2,
          clientId: _peerKey,
        );

        expect(session.containerUploads.single.text, _wgConfig);
        expect(session.commands.last, contains('syncconf'));
      },
    );

    test('a peer that was never out is left alone', () async {
      session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          _wgConfig;

      await restoreClient(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
      );

      expect(session.containerUploads, isEmpty);
      expect(session.commands, isNot(contains(contains('syncconf'))));
    });

    test('an XRay client is written back with the flow of the inbound', () {
      final without = removeXrayClients(_xrayConfig(), {'issued-uuid'});
      final restored = restoreXrayClient(
        without!,
        'issued-uuid',
        flow: 'xtls-rprx-vision',
      );

      expect(restored, contains('issued-uuid'));
      expect(restored, contains('xtls-rprx-vision'));
    });

    test('a client that is already there is not written twice', () {
      expect(restoreXrayClient(_xrayConfig(), 'issued-uuid', flow: ''), isNull);
    });
  });

  group('holding an access by hand', () {
    test('the peer goes out of the interface and the row says so', () async {
      session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          _wgConfig;
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable([
        const ServerClient(clientId: _peerKey, name: 'Ноутбук'),
      ]);

      final clients = await setClientPaused(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        paused: true,
      );

      expect(clients.single.paused, isTrue);
      expect(session.containerUploads.first.text, contains('#PublicKey'));
      expect(session.commands.last, contains('syncconf'));
    });

    test(
      'a peer already out, or not there, is neither written nor reloaded',
      () async {
        final paths = containerPathsOf(DockerContainer.awg2);
        final held = commentPeerSection(_wgConfig, _peerKey);
        session.containerFiles[paths.config] = held;

        for (final clientId in [_peerKey, _goneKey]) {
          await setClientPaused(
            session: session,
            container: DockerContainer.awg2,
            clientId: clientId,
            paused: true,
          );
        }

        expect(session.containerFiles[paths.config], held);
        expect(
          session.containerUploads.map((upload) => upload.path),
          isNot(contains(paths.config)),
        );
        expect(session.commands, isNot(contains(contains('syncconf'))));
      },
    );

    test(
      'a config that cannot be written reloads nothing and leaves the row',
      () async {
        final config = containerPathsOf(DockerContainer.awg2).config;
        session
          ..containerFiles[config] = _wgConfig
          ..failWith(
            config,
            const ServerFailure(ServerFailureReason.containerMissing),
          );

        await expectLater(
          setClientPaused(
            session: session,
            container: DockerContainer.awg2,
            clientId: _peerKey,
            paused: true,
          ),
          throwsA(const ServerFailure(ServerFailureReason.containerMissing)),
        );

        expect(session.containerUploads, isEmpty);
        expect(session.commands, isNot(contains(contains('syncconf'))));
      },
    );

    test('the container is written before the row that claims it', () async {
      session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          _wgConfig;
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable([
        const ServerClient(clientId: _peerKey, name: 'Ноутбук'),
      ]);

      await setClientPaused(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        paused: true,
      );

      final written = session.containerUploads.map((upload) => upload.path);
      expect(written.first, containerPathsOf(DockerContainer.awg2).config);
      expect(written.last, clientsTablePath(DockerContainer.awg2));
    });

    test('letting it back in clears the row before the peer returns', () async {
      session.containerFiles[containerPathsOf(DockerContainer.awg2)
          .config] = commentPeerSection(
        _wgConfig,
        _peerKey,
      );
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable([
        const ServerClient(clientId: _peerKey, name: 'Ноутбук', paused: true),
      ]);

      final clients = await setClientPaused(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        paused: false,
      );

      expect(clients.single.paused, isFalse);
      expect(
        session.containerUploads.first.path,
        clientsTablePath(DockerContainer.awg2),
      );
      expect(session.containerUploads.last.text, _wgConfig);
    });

    test('the row of a held XRay access survives the read', () async {
      session.containerFiles[xrayContainerPaths.config] = _xrayConfig();
      session.containerFiles[clientsTablePath(
        DockerContainer.xray,
      )] = encodeClientsTable([
        const ServerClient(
          clientId: 'held-uuid',
          name: 'На выходные',
          paused: true,
        ),
      ]);

      final clients = await readClients(
        session: session,
        container: DockerContainer.xray,
        now: _now,
      );

      expect(clients.first.clientId, 'held-uuid');
      expect(clients.first.paused, isTrue);
      expect(clients.first.sweptOff, isTrue);
    });

    test('the flag makes the round trip through the table', () {
      final table = encodeClientsTable([
        const ServerClient(clientId: _peerKey, name: 'Ноутбук', paused: true),
        const ServerClient(clientId: _otherKey, name: 'Телефон'),
      ]);

      final read = parseClientsTable(table);

      expect(read.first.paused, isTrue);
      expect(read.last.paused, isFalse);
      // The original client reads the same file.
      expect(table.split('paused').length - 1, 1);
    });

    test('only a container whose accesses the app pauses is offered it', () {
      expect(canPauseAccess(DockerContainer.awg2), isTrue);
      expect(canPauseAccess(DockerContainer.xray), isTrue);
      expect(canPauseAccess(DockerContainer.openVpn), isFalse);
    });
  });

  group('the preshared key of the container', () {
    final paths = containerPathsOf(DockerContainer.awg2);

    test('marks the accesses that still hold it, paused ones too', () async {
      session.containerFiles[paths.sharedPresharedKey] = '$_containerKey\n';
      session.containerFiles[paths.config] = _keyedConfig;

      final live = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );
      final paused = wireGuardPeersIn(
        commentPeerSection(_keyedConfig, _peerKey),
        sharedKey: _containerKey,
      );

      expect(
        {for (final client in live) client.clientId: client.sharesPresharedKey},
        {_peerKey: true, _otherKey: false},
      );
      expect(paused.dormantSharing, {_peerKey});
    });

    test('a container without the file marks nobody', () async {
      session.containerFiles[paths.config] = _keyedConfig;

      final clients = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );

      expect(clients.where((client) => client.sharesPresharedKey), isEmpty);
    });

    test(
      'a new key reaches that peer alone and the old one comes back',
      () async {
        session.containerFiles[paths.config] = _keyedConfig;

        final previous = await setClientPresharedKey(
          session: session,
          container: DockerContainer.awg2,
          clientId: _peerKey,
          presharedKey: 'bmV3',
        );

        final config = session.containerFiles[paths.config];
        expect(previous, _containerKey);
        expect(
          config,
          contains('PublicKey = $_peerKey\nPresharedKey = bmV3\n'),
        );
        expect(config, contains('PresharedKey = $_ownKey'));
        expect(config, isNot(contains(_containerKey)));
        expect(session.commands.last, contains('awg syncconf awg0'));
      },
    );

    test('a paused peer keeps its block commented', () async {
      session.containerFiles[paths.config] = commentPeerSection(
        _keyedConfig,
        _peerKey,
      );

      await setClientPresharedKey(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        presharedKey: 'bmV3',
      );

      expect(
        session.containerFiles[paths.config],
        contains('#PublicKey = $_peerKey\n#PresharedKey = bmV3\n'),
      );
    });

    test('a peer the container does not have changes nothing', () async {
      session.containerFiles[paths.config] = _keyedConfig;

      await expectLater(
        setClientPresharedKey(
          session: session,
          container: DockerContainer.awg2,
          clientId: _goneKey,
          presharedKey: 'bmV3',
        ),
        throwsA(const ConfigFailure(ConfigFailureReason.malformed)),
      );
      expect(session.containerUploads, isEmpty);
    });
  });

  group('adding IPv6 to an issued access', () {
    final paths = containerPathsOf(DockerContainer.awg2);
    const config =
        '[Interface]\nPrivateKey = server\n\n'
        '[Peer]\nPublicKey = $_peerKey\nPresharedKey = $_ownKey\n'
        'AllowedIPs = 10.8.1.2/32\n\n'
        '[Peer]\nPublicKey = $_otherKey\n'
        'AllowedIPs = 10.8.1.3/32, fd12:3456:789a::a08:103/128\n';

    Future<({String address, String? previous})> add([
      String clientId = _peerKey,
    ]) => addClientIpv6(
      session: session,
      container: DockerContainer.awg2,
      clientId: clientId,
      serverAddress: 'fd12:3456:789a::1/64',
    );

    test('the peer keeps its IPv4 address and its key', () async {
      session.containerFiles[paths.config] = config;

      final added = await add();

      expect(added.address, 'fd12:3456:789a::a08:102');
      expect(
        session.containerFiles[paths.config],
        config.replaceFirst(
          'AllowedIPs = 10.8.1.2/32\n',
          'AllowedIPs = 10.8.1.2/32, fd12:3456:789a::a08:102/128\n',
        ),
      );
      expect(session.commands.last, contains('awg syncconf awg0'));
    });

    test('what the peer had is what puts it back', () async {
      session.containerFiles[paths.config] = config;
      final (address: _, :previous) = await add();

      await restoreClientAllowedIps(
        session: session,
        container: DockerContainer.awg2,
        clientId: _peerKey,
        allowedIps: previous ?? '',
      );

      expect(session.containerFiles[paths.config], config);
    });

    test('a paused peer takes it and stays paused', () async {
      session.containerFiles[paths.config] = commentPeerSection(
        config,
        _peerKey,
      );

      await add();

      expect(
        session.containerFiles[paths.config],
        contains('#AllowedIPs = 10.8.1.2/32, fd12:3456:789a::a08:102/128\n'),
      );
    });

    test('a peer that has one keeps it and nothing is written', () async {
      session.containerFiles[paths.config] = config;

      final added = await add(_otherKey);

      expect(added, (address: 'fd12:3456:789a::a08:103', previous: null));
      expect(session.containerUploads, isEmpty);
    });

    test('an address another peer holds is not taken from it', () async {
      session.containerFiles[paths.config] = config.replaceFirst(
        'a08:103/128',
        'a08:102/128',
      );

      await expectLater(
        add(),
        throwsA(const ServerFailure(ServerFailureReason.subnetExhausted)),
      );
      expect(session.containerUploads, isEmpty);
    });

    test('a paused access is read with the addresses it holds', () async {
      session.containerFiles[paths.config] = commentPeerSection(
        config,
        _otherKey,
      );
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable([
        const ServerClient(clientId: _otherKey, name: 'Phone', paused: true),
      ]);

      final clients = await readClients(
        session: session,
        container: DockerContainer.awg2,
        now: _now,
      );

      expect(clients.firstWhere((client) => client.paused).heldAddresses, [
        '10.8.1.3',
        'fd12:3456:789a::a08:103',
      ]);
    });
  });
}
