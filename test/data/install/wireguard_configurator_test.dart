import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/wireguard_configurator.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _serverPublicKey = 'c2VydmVyUHVibGljS2V5MDAwMDAwMDAwMDAwMDAwMD0=';
const String _presharedKey = 'cHJlc2hhcmVkS2V5MDAwMDAwMDAwMDAwMDAwMDAwMDA9';

const String _serverIpv6 = '''
3: awg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420 state UNKNOWN qlen 1000
    inet6 fd12:3456:789a::1/64 scope global
    inet6 fe80::1/64 scope link
''';

FakeSshSession _server({
  required DockerContainer container,
  String peers = '',
  bool patchedForIpv6 = false,
}) {
  final session = FakeSshSession()..answer('grep AllowedIPs', stdout: peers);
  if (patchedForIpv6) {
    session.answer('ip -6 addr show', stdout: _serverIpv6);
  }
  final folder = container == DockerContainer.wireGuard ? 'wireguard' : 'awg';
  session.containerFiles['/opt/amnezia/$folder/wireguard_server_public_key.key'] =
      '$_serverPublicKey\n';
  session.containerFiles['/opt/amnezia/$folder/wireguard_psk.key'] =
      '$_presharedKey\n';
  return session;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('issuing an AmneziaWG client', () {
    test('fills the model of the app, both halves of it', () async {
      final session = _server(container: DockerContainer.awg2);
      final serverConfig = await newContainerConfig(DockerContainer.awg2);

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: serverConfig,
      );

      expect(issued, isA<AwgProtocolConfig>());
      final client = (issued as AwgProtocolConfig).clientConfig!;
      expect(client.hostName, '203.0.113.10');
      expect(client.port, 55424);
      expect(client.clientIp, '10.8.1.1');
      expect(client.serverPublicKey, _serverPublicKey);
      expect(client.allowedIps, ['0.0.0.0/0', '::/0']);
      expect(client.persistentKeepAlive, '25-35');
      expect(issued.isConnectable, isTrue);
    });

    test('dials the relay of a cascade on its own port', () async {
      final plain = await newContainerConfig(DockerContainer.awg2);
      final serverConfig = AwgProtocolConfig(
        server: {
          ...plain.server,
          ConfigKeys.cascadeEndpoint: '198.51.100.7',
          ConfigKeys.cascadePort: '4500',
        },
        client: const {},
      );
      Future<ProtocolConfig> issueAt(String hostName) => issueClientConfig(
        session: _server(container: DockerContainer.awg2),
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: hostName,
        serverConfig: serverConfig,
      );

      final relayed = await issueAt('198.51.100.7');
      final named = await issueAt('vpn.example.com');

      expect((relayed as AwgProtocolConfig).clientConfig?.port, 4500);
      expect(
        relayed.client[ConfigKeys.config],
        contains('Endpoint = 198.51.100.7:4500'),
      );
      expect((named as AwgProtocolConfig).clientConfig?.port, 55424);
    });

    test('leaves out an address a patch on the server still names', () async {
      final session =
          _server(
            container: DockerContainer.awg2,
            peers: 'AllowedIPs = 10.8.1.1/32\n',
          )..answer(
            PatchEntrypoint.hooks,
            stdout:
                'iptables -t nat -A PREROUTING -j DNAT '
                '--to-destination 10.8.1.2:51413\n'
                '10.8.1.3 1\n',
          );

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      );

      expect((issued as AwgProtocolConfig).clientConfig!.clientIp, '10.8.1.4');
    });

    test('gives each access a preshared key of its own', () async {
      final session = _server(container: DockerContainer.awg2);
      final serverConfig = await newContainerConfig(DockerContainer.awg2);
      Future<String?> issue() async {
        final issued = await issueClientConfig(
          session: session,
          scripts: const ScriptRegistry(),
          container: DockerContainer.awg2,
          hostName: '203.0.113.10',
          serverConfig: serverConfig,
        );
        return (issued as AwgProtocolConfig).clientConfig!.presharedKey;
      }

      final first = await issue();
      final second = await issue();

      expect(base64.decode(first!), hasLength(32));
      expect(first, isNot(_presharedKey));
      expect(second, isNot(first));
      final peers = session.containerFiles['/opt/amnezia/awg/awg0.conf']!;
      expect(peers, contains('PresharedKey = $first\n'));
      expect(peers, contains('PresharedKey = $second\n'));
    });

    test(
      'carries the native config the original stores under `config`',
      () async {
        final session = _server(container: DockerContainer.awg2);
        final serverConfig = await newContainerConfig(DockerContainer.awg2);

        final issued = await issueClientConfig(
          session: session,
          scripts: const ScriptRegistry(),
          container: DockerContainer.awg2,
          hostName: '203.0.113.10',
          serverConfig: serverConfig,
        );

        final native = issued.client[ConfigKeys.config]! as String;
        expect(native, contains('[Interface]'));
        expect(native, contains('Endpoint = 203.0.113.10:55424'));
        expect(native, contains('DNS = 1.1.1.1, 1.0.0.1'));
        expect(native, contains('PublicKey = $_serverPublicKey'));
        expect(native, isNot(contains(r'$')));
      },
    );

    test('a key the container does not have is a failure', () async {
      final session = _server(container: DockerContainer.awg2)
        ..containerFiles.remove(
          '/opt/amnezia/awg/wireguard_server_public_key.key',
        );

      await expectLater(
        issueClientConfig(
          session: session,
          scripts: const ScriptRegistry(),
          container: DockerContainer.awg2,
          hostName: '203.0.113.10',
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
        throwsA(const ServerFailure(ServerFailureReason.containerMissing)),
      );
    });

    test('the obfuscation parameters reach the client half', () async {
      final session = _server(container: DockerContainer.awg2);
      final serverConfig = await newContainerConfig(DockerContainer.awg2);

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: serverConfig,
      );

      for (final key in ['Jc', 'Jmin', 'Jmax', 'S1', 'S2', 'S3', 'S4', 'H1']) {
        expect(issued.client[key], serverConfig.server[key], reason: key);
      }
      expect(
        issued.client[ConfigKeys.headerProtectionKey],
        serverConfig.server[ConfigKeys.headerProtectionKey],
      );
    });

    test('a parameter the server does not use leaves no empty line', () async {
      final session = _server(container: DockerContainer.awg2);
      final serverConfig = await newContainerConfig(DockerContainer.awg2);

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: serverConfig,
      );

      final native = issued.client[ConfigKeys.config]! as String;
      expect(native, isNot(contains('I1 =')));
      expect(
        RegExp(r'^\s*\S+\s*=\s*$', multiLine: true).hasMatch(native),
        isFalse,
      );
    });

    test(
      'the peer is appended to the server and synced into the interface',
      () async {
        const standing = '[Interface]\nListenPort = 55424\n\n';
        final session = _server(container: DockerContainer.awg2)
          ..containerFiles['/opt/amnezia/awg/awg0.conf'] = standing;
        final serverConfig = await newContainerConfig(DockerContainer.awg2);

        final issued = await issueClientConfig(
          session: session,
          scripts: const ScriptRegistry(),
          container: DockerContainer.awg2,
          hostName: '203.0.113.10',
          serverConfig: serverConfig,
        );

        final upload = session.containerUploads.single;
        expect(upload.path, '/opt/amnezia/awg/awg0.conf');
        expect(upload.text, startsWith(standing));
        expect(upload.text, contains('[Peer]'));
        expect(
          upload.text,
          contains('PublicKey = ${issued.client[ConfigKeys.clientPubKey]}'),
        );
        expect(upload.text, contains('AllowedIPs = 10.8.1.1/32'));
        expect(
          session.commands.any(
            (command) => command.contains('awg syncconf awg0'),
          ),
          isTrue,
        );
      },
    );

    test('the next client takes the address after the last peer', () async {
      final session = _server(
        container: DockerContainer.awg2,
        peers: 'AllowedIPs = 10.8.1.1/32\nAllowedIPs = 10.8.1.2/32\n',
      );

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      );

      expect(issued.client[ConfigKeys.clientIp], '10.8.1.3');
    });

    test('the result exports to a link the original can read', () async {
      final session = _server(container: DockerContainer.awg2);

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      );

      final server = Server(
        id: 'installed',
        name: '203.0.113.10',
        hostName: '203.0.113.10',
        containers: [
          ContainerConfig(
            containerName: DockerContainer.awg2.wireName,
            protocolConfig: issued,
          ),
        ],
        defaultContainerName: DockerContainer.awg2.wireName,
      );

      final decoded = jsonDecode(
        utf8.decode(decodeVpnLink(exportServerLink(server))!),
      ) as Map<String, Object?>;
      final restored = decodeServer(id: 'restored', json: decoded);

      expect(restored.hostName, '203.0.113.10');
      expect(restored.defaultContainer!.isConnectable, isTrue);
      final client =
          (restored.defaultContainer!.protocolConfig as AwgProtocolConfig)
              .clientConfig!;
      expect(client.clientIp, '10.8.1.1');
      expect(client.serverPublicKey, _serverPublicKey);
      expect(
        restored.defaultContainer!.protocolConfig.client[ConfigKeys.config],
        issued.client[ConfigKeys.config],
      );
    });
  });

  group('issuing on a server the IPv6 patch is on', () {
    test('the access carries both families', () async {
      final session = _server(
        container: DockerContainer.awg2,
        patchedForIpv6: true,
      );

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      );

      expect(
        issued.client[ConfigKeys.clientIp],
        '10.8.1.1, fd12:3456:789a::a08:101',
      );
      expect(
        issued.client[ConfigKeys.config],
        contains('Address = 10.8.1.1/32, fd12:3456:789a::a08:101/128'),
      );
    });

    test('the peer on the server is allowed both addresses', () async {
      final session = _server(
        container: DockerContainer.awg2,
        patchedForIpv6: true,
      );

      await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      );

      expect(
        session.containerUploads.single.text,
        contains('AllowedIPs = 10.8.1.1/32, fd12:3456:789a::a08:101/128'),
      );
    });

    test('the next address is still read past the second family', () async {
      final session = _server(
        container: DockerContainer.awg2,
        peers: 'AllowedIPs = 10.8.1.1/32, fd12:3456:789a::a08:101/128\n',
        patchedForIpv6: true,
      );

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      );

      expect(issued.client[ConfigKeys.clientIp], startsWith('10.8.1.2,'));
    });

    test('a server without the patch is issued exactly as before', () async {
      final session = _server(container: DockerContainer.awg2);

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      );

      expect(issued.client[ConfigKeys.clientIp], '10.8.1.1');
      expect(
        issued.client[ConfigKeys.config],
        contains('Address = 10.8.1.1/32'),
      );
      expect(
        session.containerUploads.single.text,
        contains('AllowedIPs = 10.8.1.1/32'),
      );
    });
  });

  group('issuing a WireGuard client', () {
    test('uses the wg binary and the wireguard folder', () async {
      final session = _server(container: DockerContainer.wireGuard);

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.wireGuard,
        hostName: 'example.test',
        serverConfig: await newContainerConfig(DockerContainer.wireGuard),
      );

      expect(issued, isA<WireGuardProtocolConfig>());
      expect(
        session.containerUploads.single.path,
        '/opt/amnezia/wireguard/wg0.conf',
      );
      expect(
        session.commands.any((command) => command.contains('wg syncconf wg0')),
        isTrue,
      );

      final native = issued.client[ConfigKeys.config]! as String;
      expect(native, contains('Endpoint = example.test:51820'));
      expect(native, isNot(contains('Jc =')));
      expect(issued.client[ConfigKeys.persistentKeepAlive], '25');
    });

    test('a server added by its IPv6 address is named in brackets', () async {
      final issued = await issueClientConfig(
        session: _server(container: DockerContainer.wireGuard),
        scripts: const ScriptRegistry(),
        container: DockerContainer.wireGuard,
        hostName: '2001:db8::10',
        serverConfig: await newContainerConfig(DockerContainer.wireGuard),
      );

      final native = issued.client[ConfigKeys.config]! as String;
      expect(native, contains('Endpoint = [2001:db8::10]:51820'));
      expect(issued.client[ConfigKeys.hostName], '2001:db8::10');
    });
  });
}
