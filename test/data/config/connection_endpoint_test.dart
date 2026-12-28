import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/connection_endpoint.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/wireguard_conf.dart';
import 'package:verqis_client/data/config/xray_flavour.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';

import 'config_fixtures.dart';

const String _newHost = '198.51.100.8';

WireGuardClientConfig _wireGuardOf(Server server, String containerName) =>
    switch (server.tunnelContainerNamed(containerName)?.protocolConfig) {
      AwgProtocolConfig(:final clientConfig?) ||
      WireGuardProtocolConfig(:final clientConfig?) => clientConfig,
      _ => fail('no WireGuard client in $containerName'),
    };

XrayClientConfig _xrayOf(Server server) =>
    switch (server.tunnelContainerNamed('amnezia-xray')?.protocolConfig) {
      XrayProtocolConfig(:final clientConfig?) => clientConfig,
      _ => fail('no XRay client'),
    };

void main() {
  group('reading the endpoint', () {
    test('the address is the default container\'s, a port per way in', () {
      final endpoint = connectionEndpointOf(
        decodeServer(id: 'a', json: twoContainerServerJson()),
      );

      expect(endpoint?.host, '203.0.113.10');
      expect(endpoint?.ways, const [
        EndpointWay(containerName: 'amnezia-awg', port: 55424),
        EndpointWay(
          containerName: 'amnezia-xray',
          port: 443,
          entrance: XrayEntrance.main,
        ),
      ]);
    });

    test('a server with nothing to dial has no endpoint', () {
      expect(
        connectionEndpointOf(
          decodeServer(id: 'a', json: amneziaAdminServerJson()),
        ),
        isNull,
      );
    });
  });

  group('moving the endpoint', () {
    test('every container dials the new address on its own new port', () {
      final server = decodeServer(id: 'a', json: twoContainerServerJson());

      final moved = withEndpoint(
        server,
        const ConnectionEndpoint(
          host: _newHost,
          ways: [
            EndpointWay(containerName: 'amnezia-awg', port: 2000),
            EndpointWay(
              containerName: 'amnezia-xray',
              port: 8443,
              entrance: XrayEntrance.main,
            ),
          ],
        ),
      );

      final awg = _wireGuardOf(moved, 'amnezia-awg');
      expect((awg.hostName, awg.port), (_newHost, 2000));
      expect(xrayEndpointOf(_xrayOf(moved).nativeConfig), (
        host: _newHost,
        port: 8443,
      ));
      expect(connectionEndpointOf(moved)?.host, _newHost);
    });

    test('without SSH the record and a name that was its address follow', () {
      final server = decodeServer(
        id: 'a',
        json: amneziaServerJson(name: '203.0.113.10'),
      );

      final moved = withEndpoint(
        server,
        const ConnectionEndpoint(
          host: _newHost,
          ways: [EndpointWay(containerName: 'amnezia-awg', port: 2000)],
        ),
      );

      expect(moved.hostName, _newHost);
      expect(moved.name, _newHost);
      expect(
        moved.defaultContainer?.protocolConfig.server[ConfigKeys.port],
        '2000',
        reason: 'an imported file mirrors its endpoint in the server half',
      );
    });

    test('with SSH the machine keeps its address and its container port', () {
      final json = amneziaServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['awg']! as Map<String, Object?>).remove('isThirdPartyConfig');
      final server = decodeServer(id: 'a', json: json).copyWith(
        credentials: const ServerCredentials(
          userName: 'root',
          secretData: 'secret',
        ),
      );

      final moved = withEndpoint(
        server,
        const ConnectionEndpoint(
          host: _newHost,
          ways: [EndpointWay(containerName: 'amnezia-awg', port: 2000)],
        ),
      );

      expect(moved.hostName, '203.0.113.10');
      expect(moved.name, 'Test server');
      expect(_wireGuardOf(moved, 'amnezia-awg').hostName, _newHost);
      expect(
        moved.defaultContainer?.protocolConfig.server[ConfigKeys.port],
        '55424',
      );
    });

    test('with SSH a machine that moved takes its session along', () {
      final json = amneziaServerJson(name: '203.0.113.10');
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['awg']! as Map<String, Object?>).remove('isThirdPartyConfig');
      final server = decodeServer(id: 'a', json: json).copyWith(
        credentials: const ServerCredentials(
          userName: 'root',
          secretData: 'secret',
        ),
      );

      final moved = withEndpoint(
        server,
        const ConnectionEndpoint(
          host: _newHost,
          ways: [EndpointWay(containerName: 'amnezia-awg', port: 2000)],
        ),
        machineMoved: true,
      );

      expect(moved.hostName, _newHost);
      expect(moved.name, _newHost);
      expect(moved.credentials, server.credentials);
      expect(
        moved.defaultContainer?.protocolConfig.server[ConfigKeys.port],
        '55424',
        reason: 'the container still listens on its own port',
      );
    });

    test('the text of an imported file moves with the fields', () {
      final server = switch (parseWireGuardConf(awgConf)) {
        Success(:final value) => decodeServer(id: 'a', json: value),
        Failure(:final failure) => fail('refused: $failure'),
      };

      final moved = withEndpoint(
        server,
        const ConnectionEndpoint(
          host: _newHost,
          ways: [EndpointWay(containerName: 'amnezia-awg', port: 2000)],
        ),
      );

      final text =
          moved.defaultContainer?.protocolConfig.client[ConfigKeys.config];
      expect(text, contains('Endpoint = $_newHost:2000\n'));
    });

    test('an imported XRay document is moved as the document itself', () {
      final server = decodeServer(id: 'a', json: xrayImportedServerJson());

      final moved = withEndpoint(
        server,
        const ConnectionEndpoint(
          host: _newHost,
          ways: [
            EndpointWay(
              containerName: 'amnezia-xray',
              port: 8443,
              entrance: XrayEntrance.main,
            ),
          ],
        ),
      );

      expect(
        xrayEndpointOf(
          jsonEncode(moved.defaultContainer?.protocolConfig.client),
        ),
        (host: _newHost, port: 8443),
      );
    });

    test('a container moved on its machine carries the port both halves', () {
      final server = decodeServer(id: 'a', json: twoContainerServerJson());

      final awg = withEntrancePort(
        server.tunnelContainerNamed('amnezia-awg')!,
        2000,
      );
      final xray = withEntrancePort(
        server.tunnelContainerNamed('amnezia-xray')!,
        8443,
      );

      expect(awg.protocolConfig.server[ConfigKeys.port], '2000');
      expect(_wireGuardOf(server.withContainer(awg), 'amnezia-awg').port, 2000);
      expect(xray.protocolConfig.server[ConfigKeys.port], '8443');
      expect(xrayEndpointOf(_xrayOf(server.withContainer(xray)).nativeConfig), (
        host: '203.0.113.20',
        port: 8443,
      ), reason: 'the address stays the one this device dials');
    });

    test('IKEv2 given an address keeps proving the name it had', () {
      final server = decodeServer(
        id: 'a',
        json: {
          'containers': [
            {
              'container': 'amnezia-ipsec',
              'ikev2': {
                'last_config': jsonEncode({
                  'hostName': 'vpn.example.com',
                  'auth': 'eap',
                  'eap_user': 'user',
                  'eap_password': 'secret',
                }),
              },
            },
          ],
          'defaultContainer': 'amnezia-ipsec',
          'hostName': 'vpn.example.com',
        },
      );

      final moved = withEndpoint(
        server,
        const ConnectionEndpoint(host: _newHost, ways: []),
      );

      expect(
        switch (moved.defaultContainer?.protocolConfig) {
          Ikev2ProtocolConfig(:final clientConfig?) => (
            clientConfig.hostName,
            clientConfig.remoteId,
          ),
          _ => null,
        },
        (_newHost, 'vpn.example.com'),
      );
    });
  });
}
