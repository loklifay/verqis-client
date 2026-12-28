import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/accesses_screen.dart';
import 'package:verqis_client/cli/tui/terminal.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/port_forwarding_codec.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/patches/isolation_patch.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';

import '../../data/config/config_fixtures.dart';
import 'tui_harness.dart';

const String _peerKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';

const String _config =
    '''
[Interface]
PrivateKey = server
ListenPort = 55424

[Peer]
PublicKey = $_peerKey
AllowedIPs = 10.8.1.2/32
''';

const String _runningAwg =
    'amnezia-awg\tUp 3 hours\t0.0.0.0:55424->55424/udp\n';

void main() {
  // Issuing reads the client template of the container out of the assets.
  TestWidgetsFlutterBinding.ensureInitialized();

  late TuiHarness harness;

  TuiHarness withAccesses({
    String running = _runningAwg,
    Directory? handover,
    Map<ServerPatchId, Map<String, Object?>> patches = const {},
  }) {
    final admin = decodeServer(
      id: 'admin',
      json: amneziaAdminServerJson(name: 'Admin'),
    );
    final harness = TuiHarness(
      handover: handover,
      servers: <String, Object?>{
        StorageKeys.serversList: <Object?>[
          encodeServer(
            admin.withContainer(
              admin.tunnelContainers.first.copyWith(patches: patches),
            ),
            includeCredentials: true,
            includeLocalState: true,
          ),
        ],
        StorageKeys.defaultServerId: 'admin',
      },
    );
    final paths = containerPathsOf(DockerContainer.awg);
    harness.fixture.ssh.session.answer('docker ps -a', stdout: running);
    harness.fixture.ssh.session.containerFiles
      ..[paths.config] = _config
      ..[paths.publicKey] = 'c2VydmVyIHB1YmxpYyBrZXkgb2YgdGhpcnR5dHdvIGI=\n'
      ..[clientsTablePath(DockerContainer.awg)] = jsonEncode(<Object?>[
        <String, Object?>{
          'clientId': _peerKey,
          'userData': <String, Object?>{'clientName': 'Laptop'},
        },
      ]);
    return harness;
  }

  setUp(() => harness = withAccesses());

  tearDown(() => harness.close());

  Future<void> openAccesses([String name = 'Admin']) async => harness.open(
    TuiAccessesScreen(harness.app, await harness.server(name), null),
  );

  String configOnServer() =>
      harness.fixture.ssh.session.containerFiles[containerPathsOf(
        DockerContainer.awg,
      ).config] ??
      '';

  Iterable<File> handedOver() => harness.fixture.directory
      .listSync()
      .whereType<File>()
      .where((File file) => file.path.endsWith('.vpn'));

  test('a server without credentials has nothing to read', () async {
    await harness.close();
    harness = TuiHarness();
    await openAccesses('Office');

    expect(
      harness.console.text,
      contains(harness.strings.serverStateNoProtocol),
    );
    expect(harness.fixture.ssh.opened, 0);

    await harness.quit();
  });

  test(
    'the accesses are read over a session closed after the reading',
    () async {
      await openAccesses();

      expect(harness.console.text, contains('Laptop'));
      expect(harness.fixture.ssh.opened, 1);
      expect(harness.fixture.ssh.session.isClosed, isTrue);

      await harness.quit();
    },
  );

  test('a session the server refuses is said instead of the list', () async {
    const refusal = SshFailure(SshFailureReason.authentication);
    harness.fixture.ssh.refusal = refusal;
    await openAccesses();

    expect(harness.console.text, contains('$refusal'));

    await harness.quit();
  });

  test('a container that is not running is said, not an empty list', () async {
    await harness.close();
    harness = withAccesses(running: 'amnezia-awg\tExited (0) 2 hours ago\t\n');
    await openAccesses();

    expect(
      harness.console.text,
      contains(harness.strings.failureServerContainerStopped),
    );
    expect(harness.console.text, isNot(contains('Laptop')));

    await harness.quit();
  });

  group('revoking', () {
    test('d asks first, and a no keeps the access', () async {
      await openAccesses();

      await harness.console.letter('d');
      expect(
        harness.console.text,
        contains('${harness.strings.commonDelete} Laptop [y/n]: ▏'),
      );
      await harness.console.type('n');
      await harness.console.key(TuiKey.enter);

      expect(configOnServer(), contains(_peerKey));

      await harness.quit();
    });

    test('a yes takes the peer off the container', () async {
      await openAccesses();

      await harness.console.letter('d');
      await harness.console.type('y');
      await harness.console.key(TuiKey.enter);

      expect(configOnServer(), isNot(contains(_peerKey)));
      expect(configOnServer(), contains('[Interface]'));

      await harness.quit();
    });
  });

  group('revoking an access patches name', () {
    final rule = ForwardingRule(
      id: 'rule-1',
      name: 'Rule',
      ports: const [PortRange(51413, 51413)],
      protocol: ForwardedProtocol.tcp,
      targetAddress: '10.8.1.2',
      createdAt: DateTime.utc(2026, 12, 7),
    );

    setUp(() async {
      await harness.close();
      harness = withAccesses(
        patches: {
          ServerPatchId.portForwarding: encodePortForwarding(
            PortForwarding(rules: [rule]),
          ),
          ServerPatchId.isolation: encodeIsolatedAddresses([
            '10.8.1.2',
            '10.8.1.9',
          ]),
        },
      );
      harness.fixture.ssh.session
        ..containerFiles[PatchEntrypoint.script] =
            '#!/bin/bash\ntail -f /dev/null\n'
        ..answer(
          'show all',
          stdout: 'peer: $_peerKey\n  allowed ips: 10.8.1.2/32\n',
        );
    });

    Future<ContainerConfig> stored() async =>
        (await harness.server('Admin')).tunnelContainers.first;

    test('names the ports, and takes them and the isolation away', () async {
      await openAccesses();

      await harness.console.letter('d');
      expect(harness.console.text, contains('close too: 51413'));
      await harness.console.type('y');
      await harness.console.key(TuiKey.enter);
      await harness.console.settle();

      expect(configOnServer(), isNot(contains(_peerKey)));
      final left = await stored();
      expect(left.hasPatch(ServerPatchId.portForwarding), isFalse);
      expect(
        decodeIsolatedAddresses(left.settingsOfPatch(ServerPatchId.isolation)),
        ['10.8.1.9'],
      );

      await harness.quit();
    });

    test('keeps the access whose ports would not close', () async {
      harness.fixture.ssh.session.failWith(
        'flush_conntrack',
        const SshFailure(SshFailureReason.sudoRequired),
      );
      await openAccesses();

      await harness.console.letter('d');
      await harness.console.type('y');
      await harness.console.key(TuiKey.enter);
      await harness.console.settle();

      expect(configOnServer(), contains(_peerKey));
      expect((await stored()).hasPatch(ServerPatchId.portForwarding), isTrue);

      await harness.quit();
    });
  });

  group('issuing', () {
    test('a named access is issued and handed over as a file', () async {
      await openAccesses();

      await harness.console.letter('a');
      expect(
        harness.console.text,
        contains('${harness.strings.serverRenameLabel}: ▏'),
      );
      await harness.console.type('Phone');
      await harness.console.key(TuiKey.enter);

      expect(handedOver(), hasLength(1));
      expect(harness.console.text, contains('.vpn'));
      expect(configOnServer(), contains('10.8.1.'));
      await harness.fixture.service.heard(ServiceProtocol.methodReload);
      expect(harness.methods, contains(ServiceProtocol.methodReload));

      await harness.quit();
    });

    test('a file that could not be written is written again on r, without '
        'issuing another', () async {
      final parent = Directory.systemTemp.createTempSync('verqis-handover');
      addTearDown(() => parent.deleteSync(recursive: true));
      final handover = Directory('${parent.path}${Platform.pathSeparator}out');
      await harness.close();
      harness = withAccesses(handover: handover);
      await openAccesses();

      await harness.console.letter('a');
      await harness.console.type('Phone');
      await harness.console.key(TuiKey.enter);
      expect(
        harness.console.text,
        contains(harness.strings.failureStorageWriteFailed),
      );
      final peers = '[Peer]'.allMatches(configOnServer()).length;

      handover.createSync();
      await harness.console.letter('r');

      expect(
        handover.listSync().whereType<File>().where(
          (File file) => file.path.endsWith('.vpn'),
        ),
        hasLength(1),
      );
      expect('[Peer]'.allMatches(configOnServer()).length, peers);

      await harness.quit();
    });

    test('an access with no name is not issued', () async {
      await openAccesses();

      await harness.console.letter('a');
      await harness.console.key(TuiKey.enter);

      expect(handedOver(), isEmpty);
      expect(harness.fixture.ssh.opened, 1);

      await harness.quit();
    });
  });
}
