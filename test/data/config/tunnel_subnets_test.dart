import 'package:verqis_client/data/config/tunnel_subnets.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:flutter_test/flutter_test.dart';

ProtocolConfig _config({
  Map<String, Object?> server = const {},
  Map<String, Object?> client = const {},
}) => OpaqueProtocolConfig(server: server, client: client, protocolName: 'awg');

void main() {
  group('the subnet the tunnel lives in', () {
    test('is the one the server was installed with', () {
      final subnets = tunnelSubnetsOf(
        _config(
          server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
          client: {'client_ip': '10.8.1.6/32'},
        ),
      );

      expect(subnets, contains('10.8.1.0/24'));
    });

    test('is guessed from the address of an imported config', () {
      expect(tunnelSubnetsOf(_config(client: {'client_ip': '10.8.1.6/32'})), [
        '10.8.1.0/24',
      ]);
    });

    test('covers the second family with its own /64', () {
      expect(
        tunnelSubnetsOf(
          _config(client: {'client_ip': '10.8.1.6/32, fd42:42:42::6/128'}),
        ),
        ['10.8.1.0/24', 'fd42:42:42::/64'],
      );
    });

    test('is named once when both halves agree', () {
      expect(
        tunnelSubnetsOf(
          _config(
            server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
            client: {'client_ip': '10.8.1.6/32'},
          ),
        ),
        ['10.8.1.0/24'],
      );
    });

    test('keeps the bits of a prefix that ends inside a byte', () {
      for (final (address, cidr, network) in [
        ('10.200.16.0', '9', '10.128.0.0/9'),
        ('10.8.200.0', '17', '10.8.128.0/17'),
        ('10.8.16.0', '20', '10.8.16.0/20'),
        ('10.8.31.200', '20', '10.8.16.0/20'),
        ('10.8.1.200', '25', '10.8.1.128/25'),
        ('10.8.1.7', '31', '10.8.1.6/31'),
      ]) {
        expect(
          tunnelSubnetsOf(
            _config(server: {'subnet_address': address, 'subnet_cidr': cidr}),
          ),
          [network],
          reason: '$address/$cidr',
        );
      }
    });

    test('takes no guess inside the subnet the server names', () {
      expect(
        tunnelSubnetsOf(
          _config(
            server: {'subnet_address': '10.8.0.0', 'subnet_cidr': '16'},
            client: {'client_ip': '10.8.1.6/32'},
          ),
        ),
        ['10.8.0.0/16'],
      );
    });

    test('is nothing at all where there is no address to read', () {
      expect(tunnelSubnetsOf(_config()), isEmpty);
    });
  });

  group('a subnet declared by hand', () {
    test('replaces the guess for its family and leaves the other guessed', () {
      expect(
        tunnelSubnetSources(
          _config(client: {'client_ip': '10.8.1.6/32, fd42:42:42::6/128'}),
          declared: ['10.8.1.6/32'],
        ),
        [
          (network: '10.8.1.6/32', origin: TunnelSubnetOrigin.declared),
          (network: 'fd42:42:42::/64', origin: TunnelSubnetOrigin.guessed),
        ],
      );
    });

    test('outranks the subnet the server half names', () {
      expect(
        tunnelSubnetsOf(
          _config(
            server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
            client: {'client_ip': '10.8.1.6/32'},
          ),
          declared: ['10.8.0.0/16'],
        ),
        ['10.8.0.0/16'],
      );
    });

    test('tells the server half from a guess', () {
      expect(
        tunnelSubnetSources(
          _config(
            server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
            client: {'client_ip': '10.8.1.6/32, fd42:42:42::6/128'},
          ),
        ).map((subnet) => subnet.origin),
        [TunnelSubnetOrigin.server, TunnelSubnetOrigin.guessed],
      );
    });
  });

  group('where the server answers inside the tunnel', () {
    test('is the address the server was installed with', () {
      final config = _config(
        server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
        client: {'client_ip': '10.8.1.6/32'},
      );

      expect(serverTunnelAddresses(config), ['10.8.1.0']);
    });

    test('is never the first client, which takes .1', () {
      final config = _config(
        server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
        client: {'client_ip': '10.8.1.2/32'},
      );

      expect(serverTunnelAddresses(config), isNot(contains('10.8.1.1')));
    });

    test('is the network address of a guessed subnet', () {
      expect(
        serverTunnelAddresses(_config(client: {'client_ip': '10.8.1.6/32'})),
        ['10.8.1.0'],
      );
    });

    test('is the first address of the second family', () {
      expect(
        serverTunnelAddresses(
          _config(client: {'client_ip': '10.8.1.6/32, fd42:42:42::6/128'}),
        ),
        ['10.8.1.0', 'fd42:42:42::1'],
      );
    });

    test('is not the device itself', () {
      final config = _config(
        server: {'subnet_address': '10.8.1.0', 'subnet_cidr': '24'},
        client: {'client_ip': '10.8.1.0/32'},
      );

      expect(serverTunnelAddresses(config), isEmpty);
    });

    test('follows a declared subnet', () {
      expect(
        serverTunnelAddresses(
          _config(client: {'client_ip': '10.8.1.6/32'}),
          declared: ['10.8.0.0/16'],
        ),
        ['10.8.0.0'],
      );
    });

    test('is none for a declared single address', () {
      expect(
        serverTunnelAddresses(
          _config(client: {'client_ip': '10.8.1.6/32'}),
          declared: ['10.8.1.6/32'],
        ),
        isEmpty,
      );
    });
  });
}
