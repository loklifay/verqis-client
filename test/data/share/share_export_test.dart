import 'dart:convert';

import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/awg_conf.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/qr_chunks.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/config/xray_outbound_migration.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/share/share_export.dart';
import 'package:verqis_client/data/ssh/private_key.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import '../config/config_fixtures.dart';

Server _server({bool withCredentials = true}) {
  final decoded = decodeServer(id: 'id', json: amneziaServerJson());
  return Server(
    id: decoded.id,
    name: decoded.name,
    hostName: decoded.hostName,
    containers: [
      ...decoded.containers,
      const ContainerConfig(
        containerName: 'amnezia-wireguard',
        protocolConfig: WireGuardProtocolConfig(server: {}, client: {}),
      ),
    ],
    defaultContainerName: decoded.defaultContainerName,
    credentials: withCredentials
        ? const ServerCredentials(userName: 'root', secretData: 'secret')
        : null,
    dns1: decoded.dns1,
    dns2: decoded.dns2,
    raw: decoded.raw,
  );
}

void main() {
  group('what goes into a shared config', () {
    test(
      'the Drive grant never leaves, the XDRIVE entrance only when chosen',
      () {
        const xray = ContainerConfig(
          containerName: 'amnezia-xray',
          protocolConfig: XrayProtocolConfig(
            server: {
              'xray_xdrive': true,
              'xray_xdrive_client_id': 'id',
              'xray_xdrive_client_secret': 'secret',
              'xray_xdrive_refresh_token': '1//r',
              'xray_xdrive_folder': 'folder',
            },
            client: {
              'config': '{}',
              'xdrive_config': '{"drive":true}',
              'first_entrance': 'xdrive',
            },
            protocolName: 'xray',
            clientConfig: XrayClientConfig(
              nativeConfig: '{}',
              entrances: {XrayEntrance.xdrive: '{"drive":true}'},
              first: XrayEntrance.xdrive,
            ),
          ),
        );
        const server = Server(
          id: 'a',
          name: 'x',
          hostName: '203.0.113.20',
          containers: [xray],
        );

        XrayProtocolConfig sent({required bool include}) =>
            connectionServer(
                  server,
                  [xray],
                  policy: TrafficPolicy.empty,
                  includeXdrive: include,
                ).containers.single.protocolConfig
                as XrayProtocolConfig;

        for (final include in [false, true]) {
          expect(
            sent(include: include).server.keys,
            isNot(contains('xray_xdrive_refresh_token')),
          );
          expect(
            sent(include: include).server.keys,
            isNot(contains('xray_xdrive_client_secret')),
          );
        }
        expect(sent(include: false).client, isNot(contains('xdrive_config')));
        expect(
          sent(include: false).clientConfig?.documentOf(XrayEntrance.xdrive),
          isNull,
        );
        expect(sent(include: false).clientConfig?.chosen, XrayEntrance.main);
        expect(
          sent(include: true).clientConfig?.documentOf(XrayEntrance.xdrive),
          '{"drive":true}',
        );
      },
    );

    test('the keys of a bucket never leave in the server half', () {
      const xray = ContainerConfig(
        containerName: 'amnezia-xray',
        protocolConfig: XrayProtocolConfig(
          server: {
            'xray_xdrive': true,
            'xray_xdrive_storage': 's3',
            'xray_xdrive_s3_endpoint': 'https://storage.example.com',
            'xray_xdrive_s3_bucket': 'exchange',
            'xray_xdrive_s3_access_key': 'AKIAIOSFODNN7EXAMPLE',
            'xray_xdrive_s3_secret_key': 'secret',
            'xray_xdrive_folder': 'x-a1b2c3d4',
          },
          client: {'config': '{}'},
          protocolName: 'xray',
        ),
      );
      const server = Server(
        id: 'a',
        name: 'x',
        hostName: '203.0.113.20',
        containers: [xray],
      );

      final sent = connectionServer(
        server,
        [xray],
        policy: TrafficPolicy.empty,
        includeXdrive: true,
      ).containers.single.protocolConfig;

      expect(sent, isA<XrayProtocolConfig>());
      if (sent is! XrayProtocolConfig) return;
      expect(sent.server.keys, isNot(contains('xray_xdrive_s3_access_key')));
      expect(sent.server.keys, isNot(contains('xray_xdrive_s3_secret_key')));
      expect(offeredXdriveGrant(xray), isA<XrayS3Grant>());
    });

    test('a connection config carries one container and no SSH access', () {
      final server = _server();
      final shared = connectionServer(server, [
        server.containers.first,
      ], policy: TrafficPolicy.empty);

      expect(shared.containers.single.containerName, 'amnezia-awg');
      expect(shared.credentials, isNull);

      final json = encodeServer(shared);
      expect(json[ConfigKeys.userName], isNull);
      expect(json[ConfigKeys.password], isNull);
    });

    test('a full access config keeps SSH and drops every client half', () {
      final shared = fullAccessServer(_server());

      expect(shared.containers, hasLength(2));
      expect(shared.credentials, isNotNull);
      for (final container in shared.containers) {
        expect(container.protocolConfig.client, isEmpty);
        expect(container.protocolConfig.isConnectable, isFalse);
      }

      final json = encodeServer(shared, includeCredentials: true);
      expect(json[ConfigKeys.userName], 'root');
    });

    test('a key carries the access name beside the server name', () {
      final server = _server();

      expect(
        connectionServer(
          server,
          [server.containers.first],
          policy: TrafficPolicy.empty,
          accessName: 'Phone',
        ).name,
        'Test server · Phone',
      );
      expect(
        connectionServer(server, [
          server.containers.first,
        ], policy: TrafficPolicy.empty).name,
        'Test server',
      );
    });

    test('a key names AmneziaDNS where this device asks it', () {
      final server = withAmneziaDnsService(_server());

      expect(
        connectionServer(server, [
          server.containers.first,
        ], policy: TrafficPolicy.empty).dns1,
        AmneziaDns.address,
      );
      expect(
        connectionServer(server, [
          server.containers.first,
        ], policy: TrafficPolicy(useAmneziaDns: false)).dns1,
        server.dns1,
      );
    });

    test('server keys this port does not model survive the trip', () {
      final server = _server();
      final shared = connectionServer(server, [
        server.containers.first,
      ], policy: TrafficPolicy.empty);
      final container =
          (encodeServer(shared)[ConfigKeys.containers]! as List).first
              as Map<String, Object?>;

      expect(
        (container['awg']! as Map<String, Object?>)['transport_proto'],
        'udp',
      );
    });
  });

  group('the amnezia format', () {
    test('the link reads back as the same server', () {
      final server = _server();
      final payload = amneziaPayload(
        connectionServer(server, [
          server.containers.first,
        ], policy: TrafficPolicy.empty),
      );

      expect(payload.fileName, 'Test server.vpn');
      final imported = importConfigFromText(payload.text);
      expect(imported, isA<Success<ImportedConfig>>());
      expect(
        (imported as Success<ImportedConfig>).value.server.hostName,
        server.hostName,
      );
    });

    test('the link carries a symbol or a flag but not a picture', () {
      ChosenIcon? arrived(ChosenIcon icon) {
        final server = _server().copyWith(icon: icon);
        final payload = amneziaPayload(
          connectionServer(server, [
            server.containers.first,
          ], policy: TrafficPolicy.empty),
        );
        return (importConfigFromText(
          payload.text,
        ) as Success<ImportedConfig>).value.server.icon;
      }

      expect(arrived(const FlagIcon('de')), const FlagIcon('de'));
      expect(
        arrived(const SymbolIcon(IconSymbol.home)),
        const SymbolIcon(IconSymbol.home),
      );
      expect(arrived(PictureIcon('a' * 64)), isNull);
    });

    test('the codes read back as the same server', () {
      final server = _server();
      final payload = amneziaPayload(
        connectionServer(server, [
          server.containers.first,
        ], policy: TrafficPolicy.empty),
      );

      final collector = QrChunkCollector();
      var assembled = collector.add(payload.qrCodes.first);
      for (final code in payload.qrCodes.skip(1)) {
        assembled = collector.add(code);
      }

      expect(assembled, isNotNull);
      expect(vpnLinkOf(assembled!), payload.text);
      final imported = importConfigFromBytes(assembled);
      expect(imported, isA<Success<ImportedConfig>>());
      expect(
        (imported as Success<ImportedConfig>).value.server.name,
        'Test server',
      );
    });

    test('a config with SSH access is only shared when asked for', () {
      final payload = amneziaPayload(
        fullAccessServer(_server()),
        includeCredentials: true,
      );
      final imported = importConfigFromText(payload.text);

      expect(
        (imported as Success<ImportedConfig>)
            .value
            .server
            .credentials
            ?.userName,
        'root',
      );
    });

    test('the link is the compact key, the file the whole one', () {
      final client = {
        ...awgClientConfig(),
        ConfigKeys.clientPubKey: serverPublicKey,
        ConfigKeys.clientId: serverPublicKey,
      };
      final conf = awgClientConf(
        client,
        primaryDns: ProtocolDefaults.primaryDns,
        secondaryDns: ProtocolDefaults.secondaryDns,
      )!;
      final server = Server(
        id: 'id',
        name: 'Test server',
        hostName: '203.0.113.10',
        containers: [
          ContainerConfig(
            containerName: 'amnezia-awg',
            protocolConfig: AwgProtocolConfig(
              server: const {'port': '55424'},
              client: {...client, ConfigKeys.config: conf},
            ),
          ),
        ],
        defaultContainerName: 'amnezia-awg',
      );

      final payload = amneziaPayload(server);

      expect(payload.whole, isNotNull);
      expect(payload.fileText, payload.whole!.text);
      expect(payload.text.length, lessThan(payload.whole!.text.length));
      expect(
        resolveQrCodes(payload.whole!.qrCodes),
        isA<QrAssembled>().having(
          (read) => vpnLinkOf(read.payload),
          'link',
          payload.whole!.text,
        ),
      );
      expect(
        payload.qrCodes.length,
        lessThanOrEqualTo(payload.whole!.qrCodes.length),
      );
      final imported = importConfigFromText(payload.text);
      final container =
          (imported as Success<ImportedConfig>).value.server.containers.single;
      expect(container.protocolConfig.isConnectable, isTrue);
      expect(container.protocolConfig.client[ConfigKeys.config], conf);
    });

    test('a key with nothing to leave out has no second form', () {
      final server = _server();
      final payload = amneziaPayload(
        connectionServer(server, [
          server.containers.first,
        ], policy: TrafficPolicy.empty),
      );

      expect(payload.whole, isNull);
      expect(payload.fileText, payload.text);
    });

    test('an XRay server goes to the original in the lists it reads', () {
      final payload = amneziaPayload(
        decodeServer(id: 'x', json: xrayIssuedServerJson()),
      );

      final sent = jsonDecode(
        utf8.decode(decodeVpnLink(payload.text)!),
      ) as Map<String, Object?>;
      final container =
          (sent['containers']! as List).single as Map<String, Object?>;
      final client = jsonDecode(
        (container['xray']! as Map<String, Object?>)['last_config']! as String,
      ) as Map<String, Object?>;
      expect(
        jsonDecode(client['config']! as String),
        withLegacyProxies(xrayDocument()),
      );
    });
  });

  group('closing the key on the way out', () {
    Server withSecret(String secret) => _server().copyWith(
      credentials: ServerCredentials(userName: 'root', secretData: secret),
    );

    test('a key travels closed and the same key comes back', () async {
      final closed = await serverWithClosedKey(
        withSecret(_ed25519Key),
        'the passphrase',
      );
      final secret = closed.credentials!.secretData;

      expect(isEncryptedPrivateKey(secret), isTrue);
      expect(
        await readablePrivateKey(secret, passphrase: 'the passphrase'),
        isNotNull,
      );
    });

    test('the closed key is what the config carries', () async {
      final payload = amneziaPayload(
        await serverWithClosedKey(
          fullAccessServer(withSecret(_ed25519Key)),
          'the passphrase',
        ),
        includeCredentials: true,
      );
      final imported =
          importConfigFromText(payload.text) as Success<ImportedConfig>;

      expect(
        isEncryptedPrivateKey(imported.value.server.credentials!.secretData),
        isTrue,
      );
    });

    test('an empty passphrase leaves the key alone', () async {
      final closed = await serverWithClosedKey(withSecret(_ed25519Key), '');

      expect(closed.credentials!.secretData, _ed25519Key);
    });

    test('a machine reached by password has nothing to close', () async {
      final closed = await serverWithClosedKey(withSecret('secret'), 'phrase');

      expect(closed.credentials!.secretData, 'secret');
    });
  });

  group('the native format', () {
    test('a WireGuard family container gives its own conf file', () {
      const text = '[Interface]\nPrivateKey = key\n\n[Peer]\nEndpoint = h:1\n';
      final server = Server(
        id: 'id',
        name: 'Берлин/1',
        hostName: '203.0.113.10',
        containers: const [
          ContainerConfig(
            containerName: 'amnezia-awg',
            protocolConfig: AwgProtocolConfig(
              server: {},
              client: {ConfigKeys.config: text},
            ),
          ),
        ],
      );

      final payload = nativePayload(server, server.containers.single);

      expect(payload?.text, text);
      expect(payload?.fileName, 'Берлин_1.conf');
      expect(payload?.qrCodes, [text]);
    });

    test('a conf no single code holds goes as a series', () {
      final text = '[Interface]\n${'# padding line\n' * 300}[Peer]\n';
      final server = Server(
        id: 'id',
        name: 'long',
        hostName: '203.0.113.10',
        containers: [
          ContainerConfig(
            containerName: 'amnezia-awg',
            protocolConfig: AwgProtocolConfig(
              server: const {},
              client: {ConfigKeys.config: text},
            ),
          ),
        ],
      );

      final payload = nativePayload(server, server.containers.single);

      expect(payload!.isSeries, isTrue);
      final reading = resolveQrCodes(payload.qrCodes);
      expect(reading, isA<QrAssembled>());
      expect(utf8.decode((reading as QrAssembled).payload), text);
    });

    test('an XRay container gives the document it runs', () {
      final document = jsonEncode(<String, Object?>{
        'inbounds': <Object?>[],
        'outbounds': <Object?>[],
      });
      final server = Server(
        id: 'id',
        name: 'x',
        hostName: '203.0.113.20',
        containers: [
          ContainerConfig(
            containerName: 'amnezia-xray',
            protocolConfig: XrayProtocolConfig(
              server: const {},
              client: const {},
              protocolName: 'xray',
              clientConfig: XrayClientConfig(nativeConfig: document),
            ),
          ),
        ],
      );

      final payload = nativePayload(server, server.containers.single);

      expect(payload?.text, document);
      expect(payload?.fileName, 'x.json');
    });

    test('an XRay document names its server the way released cores read', () {
      final server = decodeServer(id: 'x', json: xrayIssuedServerJson());

      final payload = nativePayload(server, server.containers.single);

      expect(jsonDecode(payload!.text), xrayDocument());
    });

    test('a MASQUE entrance gives its own document beside the main one', () {
      ContainerConfig xray({required bool masque, String? document}) =>
          ContainerConfig(
            containerName: 'amnezia-xray',
            protocolConfig: XrayProtocolConfig(
              server: {'xray_masque': masque},
              client: const {},
              protocolName: 'xray',
              clientConfig: XrayClientConfig(
                nativeConfig: '{}',
                entrances: {XrayEntrance.masque: ?document},
              ),
            ),
          );
      final issued = xray(masque: true, document: '{"outbounds":[]}');
      final server = Server(
        id: 'id',
        name: 'x',
        hostName: '203.0.113.20',
        containers: [issued],
      );

      final payload = masquePayload(server, issued);

      expect(payload?.text, '{"outbounds":[]}');
      expect(payload?.fileName, 'x.masque.json');
      expect(offersMasque(issued), isTrue);
      expect(offersMasque(xray(masque: false)), isFalse);
      expect(masquePayload(server, xray(masque: true)), isNull);
    });

    test('a container with no client half has no native form', () {
      final server = _server();
      final wireGuard = server.containers.last;

      expect(nativePayload(server, wireGuard), isNull);
    });
  });

  group('the link format', () {
    ContainerConfig xray(Map<String, Object?> kcpSettings) => ContainerConfig(
      containerName: 'amnezia-xray',
      protocolConfig: XrayProtocolConfig(
        server: const {},
        client: const {},
        protocolName: 'xray',
        clientConfig: XrayClientConfig(
          nativeConfig: jsonEncode(<String, Object?>{
            'outbounds': <Object?>[
              <String, Object?>{
                'protocol': 'trojan',
                'settings': <String, Object?>{
                  'address': '203.0.113.20',
                  'port': 443,
                  'password': 'secret',
                },
                'streamSettings': <String, Object?>{
                  'network': 'kcp',
                  'kcpSettings': kcpSettings,
                },
              },
            ],
          }),
        ),
      ),
    );

    test('an XRay server gives a link named after the server', () {
      final container = xray(const {'mtu': 1350});
      final server = Server(
        id: 'id',
        name: 'Берлин',
        hostName: '203.0.113.20',
        containers: [container],
      );

      final payload = linkPayload(server, container);

      expect(payload?.text, startsWith('trojan://secret@203.0.113.20:443?'));
      expect(payload?.text, endsWith('#%D0%91%D0%B5%D1%80%D0%BB%D0%B8%D0%BD'));
      expect(payload?.qrCodes, [payload?.text]);
      expect(payload?.lost, isEmpty);
    });

    test('names what the link leaves behind', () {
      final container = xray(const {'mtu': 1350, 'uplinkCapacity': 5});
      final server = Server(
        id: 'id',
        name: 'x',
        hostName: '203.0.113.20',
        containers: [container],
      );

      expect(linkPayload(server, container)?.lost, [
        'streamSettings.kcpSettings.uplinkCapacity',
      ]);
    });

    test('a protocol other than XRay has none', () {
      final server = _server();

      expect(linkPayload(server, server.containers.last), isNull);
    });
  });
}

/// A throwaway Ed25519 key written by `ssh-keygen -t ed25519 -N ''`.
const String _ed25519Key = r'''
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACD32mJxpc7zlSP9muHHJuusUWw0BjyAdlElORSaFzhwUwAAAJjR7Nq20eza
tgAAAAtzc2gtZWQyNTUxOQAAACD32mJxpc7zlSP9muHHJuusUWw0BjyAdlElORSaFzhwUw
AAAEBTvSC0zO4ZpVYvqBWvKUTIMdxgeyZjaVas7lMvGJSbOffaYnGlzvOVI/2a4ccm66xR
bDQGPIB2USU5FJoXOHBTAAAAE2FtbmV6aWEtY2xpZW50QHRlc3QBAg==
-----END OPENSSH PRIVATE KEY-----
''';
