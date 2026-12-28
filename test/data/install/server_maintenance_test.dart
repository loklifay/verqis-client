import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/service_settings.dart';
import 'package:verqis_client/data/install/container_scan.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/server_maintenance.dart';
import 'package:verqis_client/data/install/ssh_password_auth.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/tunnel/tunnel_config_codec.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/service/service_container.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

/// `docker ps -a`: name, status and ports, tab separated.
const String _dockerPs =
    'amnezia-awg2\tUp 3 hours\t0.0.0.0:55424->55424/udp, :::55424->55424/udp\n'
    'amnezia-sftp\tUp 3 hours\t0.0.0.0:222->22/tcp\n'
    'amnezia-torwebsite\tUp 2 minutes\t\n'
    'amnezia-mtproxy\tUp 3 hours\t0.0.0.0:443->443/tcp\n'
    'amnezia-socks5proxy\tExited (0) 5 minutes ago\t\n'
    'amnezia-dns\tExited (137) 2 days ago\t\n';

const String _awgConfigPath = '/opt/amnezia/awg/awg0.conf';

const String _installedAwgConfig = '''
[Interface]
PrivateKey = c2VydmVyUHJpdmF0ZUtleTAwMDAwMDAwMDAwMDAwMD0=
Address = 10.8.1.0/24
ListenPort = 55424
''';

const ServerScan _awgScan = ServerScan(
  containers: [
    InstalledContainer(
      container: DockerContainer.awg2,
      port: '55424',
      transportProto: 'udp',
    ),
  ],
  services: [],
);

const Server _server = Server(
  id: 'server-1',
  name: 'vpn.example.com',
  hostName: 'vpn.example.com',
  containers: [],
  credentials: ServerCredentials(userName: 'root', secretData: 'secret'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;

  setUp(() => session = FakeSshSession());

  group('reading what is running', () {
    test('tunnels and services come out of one listing', () {
      final scan = parseRunningContainers(_dockerPs);

      expect(scan.containers.single.container, DockerContainer.awg2);
      expect(
        scan.services.map((entry) => entry.service),
        containsAll([
          ServiceContainer.sftp,
          ServiceContainer.torWebsite,
          ServiceContainer.mtProxy,
        ]),
      );
    });

    test('a service that publishes no port is still found', () {
      final scan = parseRunningContainers(_dockerPs);
      final tor = scan.services.firstWhere(
        (entry) => entry.service == ServiceContainer.torWebsite,
      );

      expect(tor.port, isNull);
    });

    test('the published port is the one on the host, not in the container', () {
      final scan = parseRunningContainers(_dockerPs);
      final sftp = scan.services.firstWhere(
        (entry) => entry.service == ServiceContainer.sftp,
      );

      expect(sftp.port, '222');
    });

    test('TProxy is known by its HTTPS port and holds both of its own', () {
      final scan = parseRunningContainers(
        'amnezia-tproxy\tUp 3 hours\t'
        '0.0.0.0:80->80/tcp, [::]:80->80/tcp, '
        '0.0.0.0:443->443/tcp, [::]:443->443/tcp\n',
      );
      final tProxy = scan.services.single;

      expect(tProxy.port, '443');
      expect(tProxy.hostPorts, ['80', '443']);
    });

    test('a container this build does not know is left out', () {
      final scan = parseRunningContainers(
        'amnezia-cloak 0.0.0.0:443->443/tcp\n',
      );

      expect(scan.containers, isEmpty);
      expect(scan.services, isEmpty);
    });

    test('a service that is not running is not one that is installed', () {
      final scan = parseRunningContainers(_dockerPs);

      expect(
        scan.services.map((entry) => entry.service),
        isNot(contains(ServiceContainer.socks5Proxy)),
      );
    });

    test('the resolver counts even stopped: it is still on the machine', () {
      expect(parseRunningContainers(_dockerPs).hasAmneziaDns, isTrue);
    });

    test('a running resolver is a service like the other five', () {
      final scan = parseRunningContainers('amnezia-dns\tUp 3 hours\t\n');

      expect(scan.hasAmneziaDns, isTrue);
      expect(scan.services.single.service, ServiceContainer.amneziaDns);
    });

    test('no resolver in the listing means it is not there', () {
      final scan = parseRunningContainers(
        'amnezia-awg2\tUp 3 hours\t0.0.0.0:55424->55424/udp\n',
      );

      expect(scan.hasAmneziaDns, isFalse);
    });

    test('a listing without the status column is read as running', () {
      final scan = parseRunningContainers(
        'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
      );

      expect(scan.containers, hasLength(1));
    });
  });

  group('reading a service off the server', () {
    test(
      'SFTP credentials come out of the command line of the image',
      () async {
        session.answer('docker inspect', stdout: '[archive:s3cret:::upload]\n');

        final settings = await readInstalledServiceSettings(
          session,
          const InstalledService(service: ServiceContainer.sftp, port: '222'),
        );

        expect(settings[ConfigKeys.userName], 'archive');
        expect(settings[ConfigKeys.password], 's3cret');
        expect(settings[ConfigKeys.port], '222');
      },
    );

    test('the SOCKS5 pair comes out of the 3proxy config', () async {
      session.containerFiles[ServicePaths.socks5Config] =
          'auth strong\nusers proxy_user:CL:hunter2\nsocks -p38080\n';

      final settings = await readInstalledServiceSettings(
        session,
        const InstalledService(service: ServiceContainer.socks5Proxy),
      );

      expect(settings[ConfigKeys.userName], 'proxy_user');
      expect(settings[ConfigKeys.password], 'hunter2');
    });

    test('the snapshot carries what the secret alone cannot say', () async {
      session.containerFiles[ServicePaths.snapshot(ServiceContainer.mtProxy)] =
          '{"mtproxy_tag":"abc","mtproxy_transport_mode":"faketls"}';
      session.containerFiles[ServicePaths.telegramSecret] =
          '0123456789abcdef0123456789abcdef\n';

      final settings = await readInstalledServiceSettings(
        session,
        const InstalledService(service: ServiceContainer.mtProxy),
      );

      expect(settings[ServiceSettingKeys.mtProxyTag], 'abc');
      expect(
        settings[ServiceSettingKeys.mtProxyTransportMode],
        ServiceDefaults.transportModeFakeTls,
      );
      expect(
        settings[ServiceSettingKeys.mtProxySecret],
        '0123456789abcdef0123456789abcdef',
      );
    });

    test('a snapshot that is not JSON does not take the secret down', () async {
      session.containerFiles[ServicePaths.snapshot(ServiceContainer.telemt)] =
          'not json at all';
      session.containerFiles[ServicePaths.telegramSecret] = 'a' * 32;

      final settings = await readInstalledServiceSettings(
        session,
        const InstalledService(service: ServiceContainer.telemt),
      );

      expect(settings[ServiceSettingKeys.telemtSecret], 'a' * 32);
    });

    test('TProxy comes back from its meta, links rebuilt', () async {
      session.containerFiles[ServicePaths.telegramSecret] = 'a' * 32;
      session.containerFiles[ServicePaths.tProxyMeta] =
          'hostname=proxy.example.com\nemail=admin@example.com\n'
          'carrier=https\nworkers=1\nhttp_port=8080\nhttps_port=8443\n';

      final settings = await readInstalledServiceSettings(
        session,
        const InstalledService(service: ServiceContainer.tProxy, port: '443'),
      );

      expect(settings[ServiceSettingKeys.tProxyHostname], 'proxy.example.com');
      expect(settings[ServiceSettingKeys.tProxyAcmeEmail], 'admin@example.com');
      expect(settings[ConfigKeys.port], '8443');
      expect(settings[ServiceSettingKeys.tProxyHttpPort], '8080');
      expect(
        settings[ServiceSettingKeys.tProxyTmeLink],
        'https://telegram.me/webproxy?server=proxy.example.com'
        '&secret=${'a' * 32}',
      );
    });

    test(
      'the onion address is what the Tor site has instead of a port',
      () async {
        session.containerFiles[ServicePaths.torHostname] =
            'abcdefghij0123456789.onion\n';

        final settings = await readInstalledServiceSettings(
          session,
          const InstalledService(service: ServiceContainer.torWebsite),
        );

        expect(settings[ServiceSettingKeys.site], 'abcdefghij0123456789.onion');
      },
    );
  });

  group('folding the scan into the server', () {
    test('a service found on the server is added with its settings', () async {
      session.containerFiles[ServicePaths.torHostname] = 'xyz.onion\n';

      final updated = await foldScanIntoServer(
        session: session,
        server: _server,
        scan: const ServerScan(
          containers: [],
          services: [InstalledService(service: ServiceContainer.torWebsite)],
        ),
      );

      expect(
        updated.serviceContainers.single.containerName,
        'amnezia-torwebsite',
      );
      expect(
        updated.serviceContainers.single.serviceSettings[ServiceSettingKeys
            .site],
        'xyz.onion',
      );
    });

    test('AmneziaDNS found on the server becomes its resolver', () async {
      final updated = await foldScanIntoServer(
        session: session,
        server: _server,
        scan: const ServerScan(
          containers: [],
          services: [InstalledService(service: ServiceContainer.amneziaDns)],
        ),
      );

      expect(
        effectiveResolver(updated, TrafficPolicy.empty).address,
        AmneziaDns.address,
      );
    });

    test('a resolver switched off stays off on the next scan', () async {
      final updated = await foldScanIntoServer(
        session: session,
        server: _server,
        scan: const ServerScan(
          containers: [],
          services: [InstalledService(service: ServiceContainer.amneziaDns)],
        ),
      );

      expect(updated.dns1, isNull, reason: 'the switch is not the record');
      expect(
        effectiveResolver(updated, TrafficPolicy(useAmneziaDns: false)).source,
        isNot(ResolverSource.amneziaDns),
      );
    });

    test('a resolver chosen by hand is not replaced', () async {
      final updated = await foldScanIntoServer(
        session: session,
        server: _server.copyWith(dns1: '9.9.9.9'),
        scan: const ServerScan(
          containers: [],
          services: [InstalledService(service: ServiceContainer.amneziaDns)],
        ),
      );

      expect(updated.dns1, '9.9.9.9');
    });

    test('what the container says wins over what was stored', () async {
      session.containerFiles[ServicePaths.socks5Config] =
          'users proxy_user:CL:changed\n';
      final stored = _server.withService(
        const ContainerConfig(
          containerName: 'amnezia-socks5proxy',
          protocolConfig: OpaqueProtocolConfig(
            server: {ConfigKeys.password: 'stale'},
            client: {},
            protocolName: 'socks5proxy',
          ),
        ),
      );

      final updated = await foldScanIntoServer(
        session: session,
        server: stored,
        scan: const ServerScan(
          containers: [],
          services: [InstalledService(service: ServiceContainer.socks5Proxy)],
        ),
      );

      expect(
        updated.serviceContainers.single.serviceSettings[ConfigKeys.password],
        'changed',
      );
    });

    test(
      'a tunnel found on the server arrives without a client half',
      () async {
        session.containerFiles[_awgConfigPath] = _installedAwgConfig;

        final updated = await foldScanIntoServer(
          session: session,
          server: _server,
          scan: _awgScan,
        );

        expect(
          updated.tunnelContainers.single.readiness,
          ContainerReadiness.needsInstall,
        );
      },
    );

    test('a tunnel already in the model is not added twice', () async {
      session.containerFiles[_awgConfigPath] = _installedAwgConfig;

      var updated = await foldScanIntoServer(
        session: session,
        server: _server,
        scan: _awgScan,
      );
      updated = await foldScanIntoServer(
        session: session,
        server: updated,
        scan: _awgScan,
      );

      expect(updated.tunnelContainers, hasLength(1));
    });

    test('a container that carries no server config is not a tunnel', () async {
      final updated = await foldScanIntoServer(
        session: session,
        server: _server,
        scan: _awgScan,
      );

      expect(updated.tunnelContainers, isEmpty);
    });
  });

  group('taking one entrance off a server that has two', () {
    ContainerConfig entrance(String name, {String port = '55424'}) =>
        ContainerConfig(
          containerName: name,
          protocolConfig: AwgProtocolConfig(
            server: {ConfigKeys.port: port},
            client: const {},
          ),
        );

    Server twoEntrances() => Server(
      id: 'server-1',
      name: 'vpn.example.com',
      hostName: 'vpn.example.com',
      containers: [
        entrance('amnezia-awg2'),
        entrance(
          'verqis-awg-alt',
          port: '55425',
        ).withPatch(ServerPatchId.portRange),
      ],
      defaultContainerName: 'amnezia-awg2',
      credentials: const ServerCredentials(
        userName: 'root',
        secretData: 'secret',
      ),
    );

    Future<Server> removeSpare() async {
      final server = twoEntrances();
      return removeProtocol(
        session: session,
        scripts: const ScriptRegistry(),
        server: server,
        container: server.tunnelContainerNamed('verqis-awg-alt')!,
      );
    }

    test('the model keeps the neighbour and its default', () async {
      final updated = await removeSpare();

      expect(updated.containers.map((entry) => entry.containerName), [
        'amnezia-awg2',
      ]);
      expect(updated.defaultContainerName, 'amnezia-awg2');
    });

    // `amnezia-awg` is a prefix of `verqis-awg-alt`.
    test('nothing names the neighbour', () async {
      await removeSpare();

      final everything = [...session.commands, ...session.scripts].join('\n');
      expect(everything, contains('verqis-awg-alt'));
      expect(
        everything.replaceAll('verqis-awg-alt', ''),
        isNot(contains('amnezia-awg2')),
      );
    });

    test('the half of a patch that lives on the machine goes too', () async {
      await removeSpare();

      expect(
        session.commands.join('\n'),
        contains('/opt/verqis/host-patches/verqis-awg-alt.portRange.sh'),
      );
    });
  });

  group('taking XRay off a server', () {
    Server withXray() => Server(
      id: 'server-1',
      name: 'vpn.example.com',
      hostName: 'vpn.example.com',
      containers: [
        ContainerConfig(
          containerName: 'amnezia-xray',
          protocolConfig: XrayProtocolConfig(
            server: const {},
            client: const {},
            protocolName: VpnProtocol.xray.wireName,
          ),
        ),
      ],
      credentials: const ServerCredentials(
        userName: 'root',
        secretData: 'secret',
      ),
    );

    Future<Server> removeXray() {
      final server = withXray();
      return removeProtocol(
        session: session,
        scripts: const ScriptRegistry(),
        server: server,
        container: server.tunnelContainerNamed('amnezia-xray')!,
      );
    }

    test('its keys go with it', () async {
      await removeXray();

      expect(
        session.commands,
        contains(contains('docker volume rm -f amnezia-xray-data')),
      );
    });

    test('a volume that stayed is a failure, not a removal', () async {
      session.answer('docker volume ls', stdout: 'amnezia-xray-data\n');

      await expectLater(
        removeXray(),
        throwsA(const ServerFailure(ServerFailureReason.dataVolumeNotRemoved)),
      );
    });
  });

  group('taking a protocol off a server', () {
    ContainerConfig awg(String name) => ContainerConfig(
      containerName: name,
      protocolConfig: const AwgProtocolConfig(
        server: {},
        client: {},
        clientConfig: WireGuardClientConfig(
          hostName: 'vpn.example.com',
          port: 55424,
          clientIp: '10.8.1.2',
          clientPrivateKey: 'client-key',
          serverPublicKey: 'server-key',
        ),
      ),
    );

    final xray = ContainerConfig(
      containerName: 'amnezia-xray',
      protocolConfig: XrayProtocolConfig(
        server: const {},
        client: const {},
        protocolName: VpnProtocol.xray.wireName,
      ),
    );

    Server serverWith(List<ContainerConfig> containers) => Server(
      id: 'server-1',
      name: 'vpn.example.com',
      hostName: 'vpn.example.com',
      containers: containers,
      defaultContainerName: containers.first.containerName,
      credentials: const ServerCredentials(
        userName: 'root',
        secretData: 'secret',
      ),
    );

    Future<Server> remove(Server server, String name) => removeProtocol(
      session: session,
      scripts: const ScriptRegistry(),
      server: server,
      container: server.tunnelContainerNamed(name)!,
    );

    test('the default moves past the spare while the first stays', () async {
      final updated = await remove(
        serverWith([xray, awg('verqis-awg-alt'), awg('amnezia-awg2')]),
        'amnezia-xray',
      );

      expect(updated.defaultContainerName, 'amnezia-awg2');
    });

    test('a protocol that is not the default leaves it alone', () async {
      final updated = await remove(
        serverWith([awg('amnezia-awg2'), xray]),
        'amnezia-xray',
      );

      expect(updated.defaultContainerName, 'amnezia-awg2');
    });

    test('the last one leaves the server with no default', () async {
      final updated = await remove(serverWith([xray]), 'amnezia-xray');

      expect(updated.tunnelContainers, isEmpty);
      expect(updated.defaultContainerName, isNull);
    });

    test('services stay when the last protocol goes', () async {
      final updated = await remove(
        withAmneziaDnsService(serverWith([xray])),
        'amnezia-xray',
      );

      expect(updated.serviceContainers, hasLength(1));
    });

    test('a container this app does not know is removed by its name', () async {
      final updated = await remove(
        serverWith([
          awg('amnezia-awg2'),
          ContainerConfig(
            containerName: 'amnezia-openvpn-cloak',
            protocolConfig: OpaqueProtocolConfig(
              server: const {},
              client: const {},
              protocolName: 'cloak',
            ),
          ),
        ]),
        'amnezia-openvpn-cloak',
      );

      expect(updated.containers.map((entry) => entry.containerName), [
        'amnezia-awg2',
      ]);
      expect(
        session.scripts.join('\n'),
        contains('docker rm -fv amnezia-openvpn-cloak'),
      );
    });

    test('FreeBSD carries one protocol, so the host is cleared', () async {
      session.system = HostSystem.freeBsd;

      final updated = await remove(
        serverWith([awg('amnezia-awg2')]),
        'amnezia-awg2',
      );

      expect(updated.tunnelContainers, isEmpty);
      final scripts = session.scripts.join('\n');
      expect(scripts, contains('rm -rf /opt/amnezia'));
      expect(scripts, isNot(contains('docker rm')));
    });
  });

  group('taking a service off a server', () {
    Future<void> remove(ServiceContainer service) => removeService(
      session: session,
      scripts: const ScriptRegistry(),
      server: withAmneziaDnsService(_server),
      service: service,
    );

    test('AmneziaDNS takes the rule set off its volume and the hook with '
        'it', () async {
      await remove(ServiceContainer.amneziaDns);

      final commands = session.commands.join('\n');
      expect(
        commands,
        contains(
          '--volumes-from ${AmneziaDns.containerName} '
          '--entrypoint rm ${AmneziaDns.containerName} -rf '
          '${AmneziaDns.dataDirectory}/managed-rules '
          '${AmneziaDns.legacyDataDirectory}/managed-rules',
        ),
      );
      expect(commands, contains('amnezia-dns.managedRules.sh'));
    });

    test('another service leaves the rule set alone', () async {
      await remove(ServiceContainer.sftp);

      expect(session.commands.join('\n'), isNot(contains('managed-rules')));
    });
  });

  group('clearing and rebooting', () {
    test('the reboot is one command and nothing is waited for', () async {
      await rebootServer(session);

      expect(session.commands.single, 'sudo reboot');
    });

    test(
      'clearing runs the script that takes the data directory too',
      () async {
        await clearServer(
          session: session,
          scripts: const ScriptRegistry(),
          server: _server,
        );

        expect(session.scripts.single, contains('/opt/amnezia'));
      },
    );

    test(
      'a server that was never given a key is cleared all the same',
      () async {
        final removed = await clearServer(
          session: session,
          scripts: const ScriptRegistry(),
          server: _server,
        );

        expect(removed, isFalse);
        expect(session.commands.join('\n'), isNot(contains('authorized_keys')));
        expect(session.scripts.single, contains('/opt/amnezia'));
      },
    );

    test('the patches come off before the script takes the rest', () async {
      final server = _server.copyWith(
        containers: [
          const ContainerConfig(
            containerName: 'amnezia-awg2',
            protocolConfig: AwgProtocolConfig(
              server: {ConfigKeys.port: '55424'},
              client: {},
            ),
          ).withPatch(ServerPatchId.pingQuiet),
        ],
      );

      await clearServer(
        session: session,
        scripts: const ScriptRegistry(),
        server: server,
      );

      expect(session.commands.join('\n'), contains('iptables -D INPUT'));
      expect(session.scripts.last, contains('/opt/amnezia'));
    });

    test('the access key comes off before the containers do', () async {
      final removed = await clearServer(
        session: session,
        scripts: const ScriptRegistry(),
        server: _server.copyWith(accessKey: _accessKey),
      );

      expect(removed, isTrue);
      expect(session.commands[1], contains(_accessKey));
      expect(session.commands[1], contains('authorized_keys'));
    });

    test('password sign-in comes back before the key it may need', () async {
      await clearServer(
        session: session,
        scripts: const ScriptRegistry(),
        server: _server.copyWith(accessKey: _accessKey),
      );

      expect(session.commands.first, sshPasswordAuthOnCommand);
    });

    test('a key that will not come off does not stop the clearing', () async {
      session.answer('authorized_keys', exitCode: 1);

      final removed = await clearServer(
        session: session,
        scripts: const ScriptRegistry(),
        server: _server.copyWith(accessKey: _accessKey),
      );

      expect(removed, isFalse);
      expect(session.scripts.single, contains('/opt/amnezia'));
    });
  });
}

const String _accessKey = 'ssh-ed25519 AAAAkeyblob verqis@Test';
