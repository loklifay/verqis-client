import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/patches/outbound_address_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

ContainerConfig _container({String? outbound, bool separateEgress = false}) =>
    ContainerConfig(
      containerName: 'amnezia-awg',
      protocolConfig: const AwgProtocolConfig(server: {}, client: {}),
      patches: <ServerPatchId, Map<String, Object?>>{
        if (outbound != null)
          ServerPatchId.outboundAddress: <String, Object?>{
            OutboundAddressPatch.addressKey: outbound,
            if (separateEgress) OutboundAddressPatch.separateEgressKey: true,
          },
      },
    );

Server _server({String? publicHost, List<ContainerConfig>? containers}) =>
    Server(
      id: 'a',
      name: 'Test',
      hostName: '203.0.113.10',
      containers: containers ?? [_container()],
      publicHost: publicHost,
    );

void main() {
  group('the address typed into the field', () {
    test('is kept as an address when that is what it is', () {
      expect(normalizePublicHost('203.0.113.10'), '203.0.113.10');
      expect(normalizePublicHost(' 2001:db8::1 '), '2001:db8::1');
    });

    test('is stored in punycode when it is a name', () {
      expect(normalizePublicHost('vpn.пример.рф'), 'vpn.xn--e1afmkfd.xn--p1ai');
      expect(normalizePublicHost('VPN.example.com'), 'vpn.example.com');
    });

    test('is nothing when it is a bare label or empty', () {
      expect(normalizePublicHost('server'), isNull);
      expect(normalizePublicHost('   '), isNull);
    });
  });

  group('the address a key goes out with', () {
    test('is the one the server was installed at by default', () {
      final server = _server();

      expect(
        endpointAddressOf(server, server.containers.single),
        '203.0.113.10',
      );
    });

    test('is the pinned outbound address when there is one', () {
      final container = _container(outbound: '203.0.113.11');
      final server = _server(containers: [container]);

      expect(endpointAddressOf(server, container), '203.0.113.11');
    });

    test('is the published name over both of them', () {
      final container = _container(outbound: '203.0.113.11');
      final server = _server(
        publicHost: 'vpn.example.com',
        containers: [container],
      );

      expect(endpointAddressOf(server, container), 'vpn.example.com');
    });

    test('is the relay of the cascade the original set up', () {
      const container = ContainerConfig(
        containerName: 'amnezia-awg',
        protocolConfig: AwgProtocolConfig(
          server: {'port': '55424', 'cascade_endpoint': '198.51.100.7'},
          client: {},
        ),
      );

      expect(
        endpointAddressOf(_server(containers: [container]), container),
        '198.51.100.7',
      );
      expect(
        endpointAddressOf(
          _server(publicHost: 'vpn.example.com', containers: [container]),
          container,
        ),
        'vpn.example.com',
      );
    });

    test('keeps the entry when the egress is kept separate', () {
      final container = _container(
        outbound: '203.0.113.11',
        separateEgress: true,
      );
      final server = _server(containers: [container]);

      // The key points at the entry, so a leaked exit address does not block it.
      expect(endpointAddressOf(server, container), '203.0.113.10');
    });
  });

  group('the stored document', () {
    test('reads the published name back', () {
      final json = <String, Object?>{
        'hostName': '203.0.113.10',
        storedPublicHostKey: 'vpn.example.com',
      };

      expect(decodeServer(id: 'a', json: json).publicHost, 'vpn.example.com');
    });

    test('does not hand the name over in an export', () {
      final exported = encodeServer(
        _server(publicHost: 'vpn.example.com'),
        includeCredentials: true,
      );

      expect(exported.containsKey(storedPublicHostKey), isFalse);
    });

    test('clearing the name is a different answer from not touching it', () {
      final server = _server(publicHost: 'vpn.example.com');

      expect(server.copyWith(name: 'Renamed').publicHost, 'vpn.example.com');
      expect(server.copyWith(clearPublicHost: true).publicHost, isNull);
    });
  });
}
