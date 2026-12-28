// Installs AmneziaWG on a throwaway FreeBSD machine over SSH, the last group
// takes it apart. Groups run under LIVE_INSTALL, LIVE_STATUS, LIVE_REBOOT, LIVE_CLEAR:
// FREEBSD_HOST=127.0.0.1 FREEBSD_PORT=2222 FREEBSD_USER=verqis FREEBSD_KEY_FILE=... FREEBSD_CLIENT_CONF=... LIVE_INSTALL=1 flutter test test_live/freebsd_live_test.dart
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/host_status.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/issue_access.dart';
import 'package:verqis_client/data/install/obfuscation_rotation.dart';
import 'package:verqis_client/data/install/server_installer.dart';
import 'package:verqis_client/data/install/server_maintenance.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

const DockerContainer _container = DockerContainer.awg2;
const String _port = '51820';

List<InstallStep> _stepsOf(List<InstallProgress> events) => [
  for (final event in events)
    if (event case InstallRunning(:final step)) step,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final hostName = liveSetting('FREEBSD_HOST', '127.0.0.1');
  final keyFile = liveSetting('FREEBSD_KEY_FILE');
  final credentials = ServerCredentials(
    userName: liveSetting('FREEBSD_USER', 'verqis'),
    secretData: keyFile.isEmpty ? '' : File(keyFile).readAsStringSync(),
    port: int.parse(liveSetting('FREEBSD_PORT', '22')),
  );

  late SshSession session;

  Future<SshSession> connect() => DartSshSession.connect(
    hostName: hostName,
    credentials: credentials,
    checkHostKey: const AnyHostKey(),
    timeout: const Duration(seconds: 60),
  );

  Future<String> ask(String command) async =>
      (await session.run(command)).output;

  Future<bool> succeeds(String command) async =>
      (await session.run(command)).exitCode == 0;

  setUp(() async => session = await connect());
  tearDown(() async => session.close());

  test('the machine is FreeBSD', () async {
    expect(await session.hostSystem(), HostSystem.freeBsd);
  });

  group('a cold install', () {
    test(
      'raises awg0 behind a NAT and hands out a working config',
      () async {
        final events = await ServerInstaller(session)
            .installServer(
              hostName: hostName,
              credentials: credentials,
              container: _container,
              serverConfig: await newContainerConfig(_container, port: _port),
            )
            .toList();

        if (events.last case InstallFailed(:final step, :final failure)) {
          fail('failed at $step: $failure');
        }
        expect(_stepsOf(events).toSet().toList(), [
          ...freeBsdInstallPlan(withAccessKey: false),
        ]);

        expect(await succeeds('kldstat -q -n if_amn'), isTrue);
        expect(await succeeds('ifconfig awg0'), isTrue);
        expect(
          await ask('sudo pfctl -a amnezia/awg -s nat 2>/dev/null'),
          contains('nat on'),
        );
        expect(
          await ask('sysrc -n amnezia_interfaces amnezia_enable'),
          allOf(contains('awg0'), contains('YES')),
        );
        expect(
          (await ask('sudo stat -f %Lp /opt/amnezia/awg/awg0.conf')).trim(),
          '600',
        );
        expect((await ask('sysctl -n net.inet.ip.forwarding')).trim(), '1');

        final issued =
            (events.last as InstallSucceeded).server.defaultContainer!;
        final conf = readString(
          issued.protocolConfig.client,
          ConfigKeys.config,
        )!;
        final target = liveSetting('FREEBSD_CLIENT_CONF');
        if (target.isNotEmpty) {
          File(target).writeAsStringSync(
            conf.replaceFirst(
              RegExp(r'^Endpoint = .*$', multiLine: true),
              'Endpoint = 127.0.0.1:$_port',
            ),
          );
        }
      },
      timeout: const Timeout(Duration(minutes: 40)),
      skip: !liveAsked('LIVE_INSTALL'),
    );

    test(
      'an access issued and revoked comes and goes on the interface',
      () async {
        final serverConfig =
            (await ServerInstaller(session)
                    .installServer(
                      hostName: hostName,
                      credentials: credentials,
                      container: _container,
                      serverConfig: await newContainerConfig(
                        _container,
                        port: _port,
                      ),
                    )
                    .toList())
                .last;
        expect(serverConfig, isA<InstallSucceeded>());
        final config = (serverConfig as InstallSucceeded)
            .server
            .defaultContainer!
            .protocolConfig;

        final extra = await issueAndRegisterClient(
          session: session,
          container: _container,
          hostName: hostName,
          serverConfig: AwgProtocolConfig(
            server: config.server,
            client: const {},
          ),
          name: 'freebsd-live',
          now: DateTime.now(),
        );
        final publicKey = readString(
          extra.config.client,
          ConfigKeys.clientPubKey,
        )!;
        expect(await ask('sudo awg show awg0 peers'), contains(publicKey));

        final listed = await readClients(
          session: session,
          container: _container,
          now: DateTime.now(),
        );
        expect(listed.map((client) => client.clientId), contains(publicKey));

        await revokeClient(
          session: session,
          container: _container,
          clientId: publicKey,
        );
        expect(
          await ask('sudo awg show awg0 peers'),
          isNot(contains(publicKey)),
        );
      },
      timeout: const Timeout(Duration(minutes: 20)),
      skip: !liveAsked('LIVE_INSTALL'),
    );

    test(
      'a rolled obfuscation keeps the interface and its NAT',
      () async {
        final current = await readServerObfuscation(
          session: session,
          container: _container,
        );
        final jc = readString(current, ConfigKeys.junkPacketCount) == '7'
            ? '6'
            : '7';

        final applied = await applyServerObfuscation(
          session: session,
          container: _container,
          settings: {...current, ConfigKeys.junkPacketCount: jc},
        );

        expect(applied[ConfigKeys.junkPacketCount], jc);
        expect(await ask('sudo awg show awg0 jc'), contains(jc));
        expect(
          await ask('sudo grep -c PostUp /opt/amnezia/awg/awg0.conf'),
          contains('1'),
        );
        expect(
          await ask('sudo pfctl -a amnezia/awg -s nat 2>/dev/null'),
          contains('nat on'),
        );
      },
      timeout: const Timeout(Duration(minutes: 20)),
      skip: !liveAsked('LIVE_INSTALL'),
    );
  });

  group('the machine screen', () {
    test(
      'reads the host and runs its two buttons through the console',
      () async {
        final status = await readHostStatus(session);

        expect(status.operatingSystem, startsWith('FreeBSD'));
        expect(status.uptime, greaterThan(Duration.zero));
        expect(status.load, hasLength(3));
        expect(status.processors, greaterThan(0));
        expect(status.memoryTotal, greaterThan(status.memoryAvailable));
        expect(status.memoryAvailable, greaterThan(0));
        expect(status.diskTotal, greaterThan(status.diskFree));
        expect(status.firewall, HostFirewall.active);
        expect(
          status.ports.map((port) => port.port),
          containsAll(<int>[22, int.parse(_port)]),
        );
        expect(status.interfaces.map((each) => each.name), contains('awg0'));
        final tunnel = status.containers.single;
        expect(tunnel.running, isTrue);

        Future<SshCommandResult> console(String command) =>
            session.run(consoleCommandOf(command, tag: 'freebsdlive'));

        final log = await console(tunnel.logCommand);
        expect(log.output, contains('awg setconf'));

        final restarted = await console(tunnel.restartCommand);
        expect(restarted.exitCode, 0, reason: restarted.output);
        expect(restarted.output, contains('awg0:'));
        expect(
          await ask('sudo pfctl -a amnezia/awg -s nat 2>/dev/null'),
          contains('nat on'),
        );
      },
      timeout: const Timeout(Duration(minutes: 10)),
      skip: !liveAsked('LIVE_STATUS'),
    );
  });

  group('a reboot', () {
    test(
      'brings the tunnel and its NAT back',
      () async {
        await rebootServer(session);
        await session.close();
        final until = DateTime.now().add(const Duration(minutes: 15));
        while (true) {
          await Future<void>.delayed(const Duration(seconds: 20));
          try {
            session = await connect();
            if (await succeeds('ifconfig awg0')) break;
            await session.close();
          } on Object {
            if (DateTime.now().isAfter(until)) rethrow;
          }
        }

        expect(
          await ask('sudo pfctl -a amnezia/awg -s nat 2>/dev/null'),
          contains('nat on'),
        );
        expect((await ask('sysctl -n net.inet.ip.forwarding')).trim(), '1');
      },
      timeout: const Timeout(Duration(minutes: 20)),
      skip: !liveAsked('LIVE_REBOOT'),
    );
  });

  group('clearing the machine', () {
    test(
      'takes the tunnel, its directory and its service entry off',
      () async {
        await clearServer(
          session: session,
          scripts: const ScriptRegistry(),
          server: Server(
            id: 'freebsd-live',
            name: hostName,
            hostName: hostName,
            containers: const [],
            credentials: credentials,
          ),
        );

        expect(await succeeds('ifconfig awg0'), isFalse);
        expect(await succeeds('sudo test -e /opt/amnezia'), isFalse);
        expect(
          await succeeds('test -e /usr/local/etc/amnezia/awg0.conf'),
          isFalse,
        );
        expect(
          await ask('sysrc -n amnezia_interfaces amnezia_enable'),
          isNot(contains('awg0')),
        );
      },
      timeout: const Timeout(Duration(minutes: 10)),
      skip: !liveAsked('LIVE_CLEAR'),
    );
  });
}
