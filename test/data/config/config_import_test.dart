import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/config/xray_outbound_migration.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'config_fixtures.dart';

ImportedConfig _imported(Result<ImportedConfig> result) => switch (result) {
  Success(:final value) => value,
  Failure(:final failure) => fail('expected a config, got $failure'),
};

AppFailure _failure(Result<ImportedConfig> result) => switch (result) {
  Success(:final value) => fail('expected a failure, got ${value.format}'),
  Failure(:final failure) => failure,
};

void main() {
  group('format detection', () {
    test('tells the six shapes apart', () {
      expect(
        detectConfigFormat(jsonEncode(amneziaServerJson())),
        ImportedConfigFormat.amnezia,
      );
      expect(detectConfigFormat(wireGuardConf), ImportedConfigFormat.wireGuard);
      expect(
        detectConfigFormat('{"inbounds":[],"outbounds":[]}'),
        ImportedConfigFormat.xray,
      );
      expect(
        detectConfigFormat('client\ndev tun\nremote 203.0.113.30 1194\n'),
        ImportedConfigFormat.openVpn,
      );
      expect(
        detectConfigFormat('[General]\nServers/serversList=@ByteArray(x)'),
        ImportedConfigFormat.backup,
      );
      expect(
        detectConfigFormat('{"displayName":"x","serverConfig":{}}'),
        ImportedConfigFormat.xraySet,
      );
      expect(detectConfigFormat('hello'), ImportedConfigFormat.invalid);
    });
  });

  group('importing', () {
    test('reads a vpn:// link', () {
      final link = exportServerLink(
        decodeServer(id: 'a', json: amneziaServerJson()),
      );

      final imported = _imported(importConfigFromText(link));
      expect(imported.format, ImportedConfigFormat.amnezia);
      expect(imported.server.name, 'Test server');
      expect(imported.server.hostName, '203.0.113.10');
      expect(imported.warning, isNull);
    });

    test('reads a bare amnezia json document', () {
      final imported = _imported(
        importConfigFromText(jsonEncode(amneziaServerJson())),
      );

      expect(imported.format, ImportedConfigFormat.amnezia);
      expect(imported.server.defaultContainer!.isConnectable, isTrue);
    });

    test('a key naming the resolver of the server records it as a service', () {
      final json = amneziaServerJson()..['dns1'] = AmneziaDns.address;

      final server = _imported(importConfigFromText(jsonEncode(json))).server;

      expect(hasAmneziaDns(server), isTrue);
      expect(server.defaultContainerName, 'amnezia-awg');
    });

    test(
      'with credentials the scan says what the server runs, not the key',
      () {
        final json = amneziaAdminServerJson()..['dns1'] = AmneziaDns.address;

        final server = _imported(importConfigFromText(jsonEncode(json))).server;

        expect(hasAmneziaDns(server), isFalse);
      },
    );

    test('reads the text of a wg0.conf', () {
      final imported = _imported(importConfigFromText(wireGuardConf));

      expect(imported.format, ImportedConfigFormat.wireGuard);
      expect(imported.server.hostName, '203.0.113.10');
      expect(imported.server.defaultContainerName, 'amnezia-wireguard');
    });

    test('a file with two peers is refused by name', () {
      final text =
          '$wireGuardConf\n[Peer]\nPublicKey = $clientPrivateKey\n'
          'Endpoint = 198.51.100.9:51820\n';

      expect(
        _failure(importConfigFromText(text)),
        const ConfigFailure(ConfigFailureReason.multiplePeers),
      );
    });

    test('every import gets its own server id', () {
      final first = _imported(importConfigFromText(wireGuardConf)).server;
      final second = _imported(importConfigFromText(wireGuardConf)).server;

      expect(first.id, isNot(second.id));
    });

    test('an openvpn container raises a warning with the dangerous lines', () {
      final imported = _imported(
        importConfigFromText(jsonEncode(openVpnServerJson())),
      );

      expect(imported.warning, isNotNull);
      expect(imported.warning!.dangerousLines, [
        'up /tmp/pwn.sh',
        'down /tmp/pwn.sh',
      ]);
    });

    test('a link with a broken tail is malformed', () {
      final link = exportServerLink(
        decodeServer(id: 'a', json: amneziaServerJson()),
      );

      expect(
        _failure(importConfigFromText('${link.substring(0, 40)}ZZZZ')),
        const ConfigFailure(ConfigFailureReason.malformed),
      );
    });

    test('empty text is malformed', () {
      expect(
        _failure(importConfigFromText('   ')),
        const ConfigFailure(ConfigFailureReason.malformed),
      );
    });

    test('a subscription config is refused with its own reason', () {
      final json = jsonEncode({
        'api_key': 'x',
        'config_version': 2,
        'protocol': 'awg',
      });

      expect(
        _failure(importConfigFromText(json)),
        const ConfigFailure(ConfigFailureReason.subscriptionNotSupported),
      );
    });

    test('a key of a later format version is refused, not misread', () {
      final json = amneziaServerJson()..['format_version'] = 2;

      expect(
        _failure(
          importConfigFromText(encodeVpnLink(utf8.encode(jsonEncode(json)))),
        ),
        const ConfigFailure(ConfigFailureReason.unsupportedVersion),
      );
    });

    test('a settings backup points at the wrong door', () {
      expect(
        _failure(
          importConfigFromText('[General]\nServers/serversList=@ByteArray(x)'),
        ),
        const ConfigFailure(ConfigFailureReason.backupFile),
      );
    });

    test('an XRay set file points at the sets sheet', () {
      const file =
          '{"displayName":"XHTTP TLS","serverConfig":{"transport":"xhttp"}}';
      expect(
        _failure(importConfigFromText(file)),
        const ConfigFailure(ConfigFailureReason.xraySetFile),
      );
    });

    test('an xray document without an outbound describes no server', () {
      expect(
        _failure(importConfigFromText('{"inbounds":[],"outbounds":[]}')),
        const ConfigFailure(ConfigFailureReason.malformed),
      );
    });

    test('an ovpn file is not supported yet', () {
      expect(
        _failure(importConfigFromText('client\ndev tun\nremote host 1194\n')),
        const ConfigFailure(ConfigFailureReason.unsupportedProtocol),
      );
    });

    test('a vless link becomes a server the tunnel can raise', () {
      final imported = _imported(
        importConfigFromText(
          'vless://4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31@vpn.example.org:443'
          '?security=reality&flow=xtls-rprx-vision'
          '&pbk=kJfn4-MXR3ZR-emfp4VIkfk_fEteZ5k4yTbvcJTHLSg&sid=a1b2#Berlin',
        ),
      );
      final container = imported.server.defaultContainer!;

      expect(imported.format, ImportedConfigFormat.xray);
      expect(imported.server.name, 'Berlin');
      expect(imported.server.hostName, 'vpn.example.org');
      expect(container.containerName, 'amnezia-xray');
      expect(container.isConnectable, isTrue);
      expect(container.protocolConfig.protocolName, 'xray');
    });

    test('a nameless link is named after its host', () {
      final imported = _imported(
        importConfigFromText('vless://uuid-1@vpn.example.org:443'),
      );

      expect(imported.server.name, 'vpn.example.org');
    });

    test('a shadowsocks link lands in its own container', () {
      final credentials = base64Url
          .encode(utf8.encode('aes-256-gcm:s3cret'))
          .replaceAll('=', '');
      final imported = _imported(
        importConfigFromText('ss://$credentials@198.51.100.7:8388#Osaka'),
      );
      final container = imported.server.defaultContainer!;

      expect(container.containerName, 'amnezia-ssxray');
      expect(container.protocolConfig.protocolName, 'ssxray');
      expect(container.isConnectable, isTrue);
      expect(imported.server.hostName, '198.51.100.7');
    });

    test('a link that is not a link at all is malformed', () {
      expect(
        _failure(importConfigFromText('vless://nonsense')),
        const ConfigFailure(ConfigFailureReason.malformed),
      );
    });

    test('a REALITY key the engine would refuse is named at import', () {
      expect(
        _failure(
          importConfigFromText(
            'vless://4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31@vpn.example.org:443'
            '?security=reality&pbk=kJfn4-MXR3ZR-emfp4VIkfk_fEteZ5k4#Berlin',
          ),
        ),
        const ConfigFailure(
          ConfigFailureReason.invalidXrayParameter,
          detail: 'publicKey',
        ),
      );
    });

    test('an AmneziaWG value the engine would refuse is named at import', () {
      expect(
        _failure(
          importConfigFromText(
            awgConf
                .replaceAll('Jmin = 40', 'Jmin = 70')
                .replaceAll('Jmax = 70', 'Jmax = 40'),
          ),
        ),
        const ConfigFailure(
          ConfigFailureReason.invalidAwgParameter,
          detail: 'Jmax',
        ),
      );
    });

    test('header protection over a padding too short for it is refused', () {
      final json = amneziaServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['awg']! as Map<String, Object?>)['last_config'] = jsonEncode(
        awgClientConfig()
          ..['HeaderProtectionKey'] = base64Encode(List.filled(32, 7)),
      );

      expect(
        _failure(importConfigFromText(jsonEncode(json))),
        const ConfigFailure(
          ConfigFailureReason.invalidAwgParameter,
          detail: 'S1',
        ),
      );
    });

    test('a value that only weakens the disguise still imports', () {
      final imported = _imported(
        importConfigFromText(awgConf.replaceAll('Jmax = 70', 'Jmax = 1600')),
      );

      expect(imported.server.defaultContainer!.isConnectable, isTrue);
    });

    test('a hysteria2 link becomes an xray server', () {
      final imported = _imported(
        importConfigFromText(
          'hysteria2://secret@vpn.example.org:443,5000-6000/'
          '?obfs=salamander&obfs-password=cry#Tallinn',
        ),
      );
      final container = imported.server.defaultContainer!;

      expect(imported.format, ImportedConfigFormat.xray);
      expect(imported.server.name, 'Tallinn');
      expect(imported.server.hostName, 'vpn.example.org');
      expect(container.containerName, 'amnezia-xray');
      expect(container.isConnectable, isTrue);
    });

    test('a hysteria2 link asking for no certificate check is refused', () {
      expect(
        _failure(
          importConfigFromText('hysteria2://secret@vpn.example.org?insecure=1'),
        ),
        const ConfigFailure(
          ConfigFailureReason.xrayFeatureRemovedUpstream,
          detail: 'allowInsecure',
        ),
      );
    });

    test('a pasted hysteria document finds its address in the settings', () {
      final imported = _imported(
        importConfigFromText(
          jsonEncode(<String, Object?>{
            'inbounds': <Object?>[
              <String, Object?>{'protocol': 'socks', 'port': 10808},
            ],
            'outbounds': <Object?>[
              <String, Object?>{
                'protocol': 'hysteria',
                'settings': <String, Object?>{
                  'version': 2,
                  'address': '203.0.113.30',
                  'port': 443,
                },
                'streamSettings': <String, Object?>{
                  'network': 'hysteria',
                  'security': 'tls',
                },
              },
            ],
          }),
        ),
      );

      expect(imported.server.hostName, '203.0.113.30');
    });

    test('a pasted xray document finds its own address', () {
      final imported = _imported(
        importConfigFromText(jsonEncode(xrayDocument())),
      );
      final container = imported.server.defaultContainer!;

      expect(imported.server.hostName, '203.0.113.20');
      expect(container.containerName, 'amnezia-xray');
      expect(container.isConnectable, isTrue);
    });

    test('a pasted document keeps its server in the settings', () {
      final imported = _imported(
        importConfigFromText(jsonEncode(withLegacyProxies(xrayDocument()))),
      );
      final config = imported.server.defaultContainer?.protocolConfig;

      expect(imported.server.hostName, '203.0.113.20');
      expect(
        config is XrayProtocolConfig
            ? jsonDecode(config.clientConfig?.nativeConfig ?? '{}')
            : null,
        xrayDocument(),
      );
    });

    test('a pasted document with two servers in one outbound is refused', () {
      final nested = withLegacyProxies(xrayDocument());
      final outbound =
          (nested['outbounds']! as List).first as Map<String, Object?>;
      final settings = outbound['settings']! as Map<String, Object?>;
      final server = (settings['vnext']! as List).single;

      expect(
        _failure(
          importConfigFromText(
            jsonEncode({
              ...nested,
              'outbounds': [
                {
                  ...outbound,
                  'settings': {
                    'vnext': [server, server],
                  },
                },
              ],
            }),
          ),
        ),
        const ConfigFailure(
          ConfigFailureReason.invalidXrayParameter,
          detail: 'vnext',
        ),
      );
    });

    test('a pasted balancer keeps only the rule that sends all to it', () {
      final imported = _imported(
        importConfigFromText(
          jsonEncode({
            ...xrayDocument(),
            'routing': {
              'balancers': [
                {
                  'tag': 'auto',
                  'selector': ['proxy'],
                },
              ],
              'rules': [
                {
                  'domain': ['geosite:category-ru'],
                  'outboundTag': 'direct',
                },
              ],
            },
            'observatory': {
              'subjectSelector': ['proxy'],
            },
          }),
        ),
      );
      final config = imported.server.defaultContainer?.protocolConfig;
      final document = switch (jsonDecode(
        config is XrayProtocolConfig
            ? config.clientConfig?.nativeConfig ?? '{}'
            : '{}',
      )) {
        final Map<String, Object?> map => map,
        _ => const <String, Object?>{},
      };

      expect(readObject(document, 'routing')['rules'], [
        {'network': 'tcp,udp', 'balancerTag': 'auto'},
      ]);
      expect(readObject(document, 'observatory'), {
        'subjectSelector': ['proxy'],
      });
    });

    test('an xray container inside an amnezia config is kept', () {
      final imported = _imported(
        importConfigFromText(
          encodeVpnLink(utf8.encode(jsonEncode(xrayServerJson()))),
        ),
      );

      expect(imported.server.containers, hasLength(1));
      expect(imported.server.defaultContainer!.isConnectable, isFalse);
    });
  });
  test('an olcRTC link is not a config', () {
    expect(
      _failure(
        importConfigFromText('olcrtc://telemost?vp8channel@room-01#key'),
      ),
      const ConfigFailure(ConfigFailureReason.malformed),
    );
  });

  test('a TUIC link names its protocol as the unsupported one', () {
    expect(
      _failure(
        importConfigFromText(
          'TUIC://4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31:pass@203.0.113.9:443#JP',
        ),
      ),
      const ConfigFailure(
        ConfigFailureReason.unsupportedProtocol,
        detail: 'tuic',
      ),
    );
  });

  test('a Shadowsocks link with a plugin names the plugin', () {
    expect(
      _failure(
        importConfigFromText(
          'ss://YWVzLTI1Ni1nY206czNjcmV0@198.51.100.7:8388'
          '?plugin=obfs-local%3Bobfs%3Dhttp#Kyoto',
        ),
      ),
      const ConfigFailure(
        ConfigFailureReason.shadowsocksPlugin,
        detail: 'obfs-local',
      ),
    );
  });

  group('a wireguard:// link', () {
    const key = 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=';
    const peer = 'gYh65aoeHjOPUQbLAZQnnJgHnd2ljBDuJNjekrDUn5Y=';

    test('becomes a WireGuard server named after its fragment', () {
      final imported = _imported(
        importConfigFromText(
          'wireguard://${Uri.encodeComponent(key)}@203.0.113.10:51820'
          '?publickey=$peer&address=10.0.0.2%2F32%2C%20fd00%3A%3A2%2F128'
          '&mtu=1280&dns=1.1.1.1&reserved=0%2C0%2C0#Oslo',
        ),
      );
      final conf = importedConfOf(imported.server.defaultContainer!);

      expect(imported.format, ImportedConfigFormat.wireGuard);
      expect(imported.server.name, 'Oslo');
      expect(imported.server.hostName, '203.0.113.10');
      expect(imported.server.defaultContainerName, 'amnezia-wireguard');
      expect(conf, contains('PrivateKey = $key'));
      expect(conf, contains('PublicKey = $peer'));
      expect(conf, contains('Address = 10.0.0.2/32, fd00::2/128'));
      expect(conf, contains('MTU = 1280'));
    });

    test('keeps a plus sign of a key left unescaped', () {
      final imported = _imported(
        importConfigFromText(
          'wireguard://${Uri.encodeComponent(key)}@[2001:db8::1]:51820'
          '?publickey=$peer&address=10.0.0.2/32',
        ),
      );

      expect(
        importedConfOf(imported.server.defaultContainer!),
        allOf(
          contains('PublicKey = $peer'),
          contains('Endpoint = [2001:db8::1]:51820'),
        ),
      );
    });

    test('with WARP reserved bytes names WARP as unsupported', () {
      expect(
        _failure(
          importConfigFromText(
            'wireguard://${Uri.encodeComponent(key)}@162.159.192.1:2408'
            '?publickey=$peer&address=172.16.0.2/32&reserved=23,104,9',
          ),
        ),
        const ConfigFailure(
          ConfigFailureReason.unsupportedProtocol,
          detail: 'WARP',
        ),
      );
    });

    test('without the peer key is malformed', () {
      expect(
        _failure(
          importConfigFromText(
            'wireguard://${Uri.encodeComponent(key)}@203.0.113.10:51820'
            '?address=10.0.0.2/32',
          ),
        ),
        const ConfigFailure(ConfigFailureReason.malformed),
      );
    });
  });

  group('a strongSwan profile', () {
    String profile(String type) => jsonEncode({
      'uuid': '4e1c7c3a-0d4b-4c43-9a1f-0f0e3b2c1a00',
      'name': 'Office',
      'type': type,
      'remote': {'addr': 'vpn.example.com'},
      'local': {'eap_id': 'someone', 'shared_secret': 'secret'},
    });

    test('becomes an IKEv2 server that can be connected with', () {
      final imported = _imported(importConfigFromText(profile('ikev2-eap')));

      expect(imported.format, ImportedConfigFormat.strongSwan);
      expect(imported.server.name, 'Office');
      expect(imported.server.hostName, 'vpn.example.com');
      expect(imported.server.defaultContainerName, 'amnezia-ipsec');
      expect(imported.server.defaultContainer!.isConnectable, isTrue);
    });

    test('of a kind Android does not raise says which', () {
      expect(
        _failure(importConfigFromText(profile('ikev2-byod-eap'))),
        const ConfigFailure(
          ConfigFailureReason.ikev2ProfileUnsupported,
          detail: 'ikev2-byod-eap',
        ),
      );
    });
  });

  group('editing an imported file', () {
    Server edited(Server server, String text) =>
        switch (withEditedConf(server, server.defaultContainerName!, text)) {
          Success(:final value) => value,
          Failure(:final failure) => fail('expected a server, got $failure'),
        };

    AppFailure refused(Server server, String text) =>
        switch (withEditedConf(server, server.defaultContainerName!, text)) {
          Success() => fail('expected a refusal'),
          Failure(:final failure) => failure,
        };

    test('takes the new text and keeps the server', () {
      final server = _imported(importConfigFromText(awgConf)).server
          .copyWith(name: 'Дом');
      final text = awgConf
          .replaceAll('Jc = 4', 'Jc = 7')
          .replaceAll('203.0.113.11:55424', '198.51.100.7:55425')
          .replaceAll('[Peer]', 'DNS = 9.9.9.9\n\n[Peer]');

      final result = edited(server, text);
      final client = result.defaultContainer!.protocolConfig.client;

      expect(result.id, server.id);
      expect(result.name, 'Дом');
      expect(result.hostName, '198.51.100.7');
      expect(result.dns1, '9.9.9.9');
      expect(client['Jc'], '7');
      expect(client['port'], 55425);
      expect(importedConfOf(result.defaultContainer!), text);
    });

    test('a name that was only the address follows the new one', () {
      final server = _imported(importConfigFromText(awgConf)).server;
      expect(server.name, server.hostName);

      final result = edited(
        server,
        awgConf.replaceAll('203.0.113.11', '198.51.100.7'),
      );

      expect(result.name, '198.51.100.7');
    });

    test('a resolver taken out of the text is dropped', () {
      final server = _imported(importConfigFromText(wireGuardConf)).server;

      final result = edited(
        server,
        wireGuardConf.replaceAll('DNS = 1.1.1.1, 1.0.0.1\n', ''),
      );

      expect(result.dns1, isNull);
      expect(result.dns2, isNull);
    });

    test('a text that turns AmneziaWG into WireGuard is refused', () {
      final server = _imported(importConfigFromText(awgConf)).server;
      final plain = awgConf
          .split('\n')
          .where((line) => !RegExp(r'^(Jc|Jmin|Jmax|H\d) =').hasMatch(line))
          .join('\n');

      expect(
        refused(server, plain),
        const ConfigFailure(ConfigFailureReason.editChangedProtocol),
      );
    });

    test('a text with a second peer is refused', () {
      final server = _imported(importConfigFromText(wireGuardConf)).server;

      expect(
        refused(
          server,
          '$wireGuardConf\n[Peer]\nPublicKey = $clientPrivateKey\n'
          'Endpoint = 198.51.100.9:51820\n',
        ),
        const ConfigFailure(ConfigFailureReason.multiplePeers),
      );
    });

    test('a text the engine would refuse is refused', () {
      final server = _imported(importConfigFromText(awgConf)).server;

      expect(
        refused(server, awgConf.replaceAll('Jmax = 70', 'Jmax = 30')),
        const ConfigFailure(
          ConfigFailureReason.invalidAwgParameter,
          detail: 'Jmax',
        ),
      );
    });

    test('a text the parser cannot read is refused', () {
      final server = _imported(importConfigFromText(wireGuardConf)).server;

      expect(
        refused(server, '[Interface]\nAddress = 10.8.1.2/32\n'),
        const ConfigFailure(ConfigFailureReason.malformed),
      );
    });

    test('a config issued by this app is not offered for editing', () {
      final server = decodeServer(id: 'a', json: amneziaServerJson());

      expect(importedConfOf(server.defaultContainer!), isNull);
    });
  });
}
