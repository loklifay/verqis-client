import 'dart:convert';

import 'package:verqis_client/data/config/awg_compact_key.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/wireguard_configurator.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';
import 'config_fixtures.dart';

const String _serverIpv6 = '''
3: awg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420 state UNKNOWN qlen 1000
    inet6 fd12:3456:789a::1/64 scope global
''';

/// A key as the share screen sends it: issued over a session, then encoded.
Future<Map<String, Object?>> _issuedKey({
  String hostName = '203.0.113.10',
  bool patchedForIpv6 = false,
}) async {
  final session = FakeSshSession()..answer('grep AllowedIPs', stdout: '');
  if (patchedForIpv6) session.answer('ip -6 addr show', stdout: _serverIpv6);
  session.containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'] =
      '$serverPublicKey\n';
  session.containerFiles['/opt/amnezia/awg/wireguard_psk.key'] =
      '$presharedKey\n';
  final issued = await issueClientConfig(
    session: session,
    scripts: const ScriptRegistry(),
    container: DockerContainer.awg2,
    hostName: hostName,
    serverConfig: await newContainerConfig(DockerContainer.awg2),
  );
  return encodeServer(
    Server(
      id: 'issued',
      name: 'Issued',
      hostName: hostName,
      containers: [
        ContainerConfig(
          containerName: DockerContainer.awg2.wireName,
          protocolConfig: issued,
        ),
      ],
      defaultContainerName: DockerContainer.awg2.wireName,
    ),
  );
}

Map<String, Object?> _awgOf(Map<String, Object?> document) =>
    ((document[ConfigKeys.containers]! as List).first
            as Map<String, Object?>)['awg']!
        as Map<String, Object?>;

Map<String, Object?> _clientOf(Map<String, Object?> document) =>
    decodeJsonObject(_awgOf(document)[ConfigKeys.lastConfig]! as String)!;

/// Through the text a link carries, as the receiving side reads it.
Map<String, Object?> _overTheWire(Map<String, Object?> document) =>
    jsonDecode(jsonEncode(document)) as Map<String, Object?>;

Map<String, Object?> _withClient(
  Map<String, Object?> document,
  Map<String, Object?> Function(Map<String, Object?> client) change,
) {
  final awg = _awgOf(document);
  return {
    ...document,
    ConfigKeys.containers: [
      {
        ...(document[ConfigKeys.containers]! as List).first
            as Map<String, Object?>,
        'awg': {
          ...awg,
          ConfigKeys.lastConfig: jsonEncode(change(_clientOf(document))),
        },
      },
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('an AmneziaWG key made compact', () {
    test('leaves out the client file and the copies of the fields', () async {
      final key = await _issuedKey();

      final compact = compactKeyDocument(key);

      final client = _clientOf(compact);
      expect(client.containsKey(ConfigKeys.config), isFalse);
      expect(client.containsKey(ConfigKeys.clientId), isFalse);
      expect(
        client[ConfigKeys.clientPubKey],
        _clientOf(key)[ConfigKeys.clientPubKey],
      );
      expect(_awgOf(compact).containsKey(ConfigKeys.junkPacketCount), isFalse);
      expect(client[ConfigKeys.junkPacketCount], isNotNull);
      expect(_awgOf(compact)[ConfigKeys.port], _awgOf(key)[ConfigKeys.port]);
      expect(
        jsonEncode(compact).length,
        lessThan(jsonEncode(key).length * 2 ~/ 3),
      );
    });

    test('comes back whole on the receiving side', () async {
      for (final key in [
        await _issuedKey(),
        await _issuedKey(hostName: '2001:db8::10', patchedForIpv6: true),
      ]) {
        final compact = compactKeyDocument(key);
        final back = completeKeyDocument(_overTheWire(compact));

        expect(_clientOf(compact).containsKey(ConfigKeys.config), isFalse);
        expect(_clientOf(back), _clientOf(key));
        expect(
          {..._awgOf(back), ConfigKeys.lastConfig: null},
          {..._awgOf(key), ConfigKeys.lastConfig: null},
        );
      }
    });

    test('keeps a client file its fields do not give back', () async {
      final key = _withClient(await _issuedKey(), (client) {
        final conf = client[ConfigKeys.config]! as String;
        return {
          ...client,
          ConfigKeys.config: conf.replaceFirst(
            '[Peer]',
            'MTU = 1280\n\n[Peer]',
          ),
        };
      });

      final compact = compactKeyDocument(key);

      expect(
        _clientOf(compact)[ConfigKeys.config],
        _clientOf(key)[ConfigKeys.config],
      );
      expect(_clientOf(completeKeyDocument(compact)), _clientOf(key));
    });

    test('keeps a server value other than the client one', () async {
      final issued = await _issuedKey();
      final key = {
        ...issued,
        ConfigKeys.containers: [
          {
            ...(issued[ConfigKeys.containers]! as List).first
                as Map<String, Object?>,
            'awg': {..._awgOf(issued), ConfigKeys.junkPacketCount: '9'},
          },
        ],
      };

      expect(_awgOf(compactKeyDocument(key))[ConfigKeys.junkPacketCount], '9');
    });

    test('leaves a key without AmneziaWG as it is', () {
      final key = _overTheWire(xrayServerJson());

      expect(compactKeyDocument(key), key);
      expect(completeKeyDocument(key), key);
    });
  });
}
