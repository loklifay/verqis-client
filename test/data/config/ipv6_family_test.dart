import 'package:verqis_client/data/config/ipv6_family.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'config_fixtures.dart';

/// A client half as the server hands it out: both families claimed, one addressed.
Map<String, Object?> _client({String clientIp = '10.8.1.2'}) => {
  ...awgClientConfig(),
  'client_ip': clientIp,
};

AwgProtocolConfig _awg(Map<String, Object?> client) =>
    AwgProtocolConfig(server: const {}, client: client);

List<String> _allowed(Map<String, Object?> client) =>
    (client['allowed_ips']! as List).cast<String>();

void main() {
  group('the three states of the second family', () {
    test('blocked keeps the route and takes the address away', () {
      final result = withIpv6Mode(
        _client(clientIp: '10.8.1.2, fd12:3456:789a::a08:102'),
        Ipv6Mode.block,
      );

      expect(_allowed(result), ['0.0.0.0/0', '::/0']);
      expect(
        result['client_ip'],
        '10.8.1.2',
        reason:
            'a route with an address behind it would be «through the tunnel»',
      );
    });

    test('past the tunnel takes both the route and the address away', () {
      final result = withIpv6Mode(
        _client(clientIp: '10.8.1.2, fd12:3456:789a::a08:102'),
        Ipv6Mode.bypass,
      );

      expect(_allowed(result), ['0.0.0.0/0']);
      expect(result['client_ip'], '10.8.1.2');
    });

    test('through the tunnel keeps the pair whole', () {
      final result = withIpv6Mode(
        _client(clientIp: '10.8.1.2, fd12:3456:789a::a08:102'),
        Ipv6Mode.tunnel,
      );

      expect(_allowed(result), ['0.0.0.0/0', '::/0']);
      expect(result['client_ip'], '10.8.1.2, fd12:3456:789a::a08:102');
    });

    test('an access with no IPv4 address stays in the tunnel', () {
      for (final mode in Ipv6Mode.values) {
        final result = withIpv6Mode(
          _client(clientIp: 'fd12:3456:789a::a08:102/128'),
          mode,
        );

        expect(_allowed(result), ['0.0.0.0/0', '::/0'], reason: mode.name);
        expect(result['client_ip'], 'fd12:3456:789a::a08:102/128');
        expect(ipv6ModeOfRoutes(result), Ipv6Mode.tunnel, reason: mode.name);
      }
    });

    test('the first family is left exactly as it arrived', () {
      for (final mode in Ipv6Mode.values) {
        final result = withIpv6Mode(_client(), mode);
        expect(_allowed(result).first, '0.0.0.0/0', reason: mode.name);
        expect(result['client_ip'], '10.8.1.2', reason: mode.name);
      }
    });
  });

  test('through the tunnel is blocking where no address was issued', () {
    final result = withIpv6Mode(_client(), Ipv6Mode.tunnel);

    expect(_allowed(result), ['0.0.0.0/0', '::/0']);
    expect(result['client_ip'], '10.8.1.2');
  });

  test('a config that names its own addresses is left alone', () {
    final split = {
      ..._client(),
      'allowed_ips': ['10.0.0.0/8', '2001:db8::/32'],
    };

    for (final mode in Ipv6Mode.values) {
      expect(_allowed(withIpv6Mode(split, mode)), [
        '10.0.0.0/8',
        '2001:db8::/32',
      ], reason: 'the split somebody made on purpose is not ours to rewrite');
    }
  });

  group('whether the family is deliberately outside the tunnel', () {
    test('only past the tunnel is', () {
      final config = _awg(_client());

      expect(leavesIpv6OutsideTheTunnel(config, Ipv6Mode.block), isFalse);
      expect(leavesIpv6OutsideTheTunnel(config, Ipv6Mode.bypass), isTrue);
      expect(leavesIpv6OutsideTheTunnel(config, Ipv6Mode.tunnel), isFalse);
    });

    test('a config the choice does not act on never is', () {
      final split = {
        ..._client(),
        'allowed_ips': ['10.0.0.0/8'],
      };

      expect(leavesIpv6OutsideTheTunnel(_awg(split), Ipv6Mode.bypass), isFalse);
    });

    test(
      'XRay leaves it only past the tunnel, having no address to carry it',
      () {
        const xray = XrayProtocolConfig(
          server: {},
          client: {},
          protocolName: 'xray',
        );

        expect(leavesIpv6OutsideTheTunnel(xray, Ipv6Mode.bypass), isTrue);
        expect(leavesIpv6OutsideTheTunnel(xray, Ipv6Mode.block), isFalse);
        expect(leavesIpv6OutsideTheTunnel(xray, Ipv6Mode.tunnel), isFalse);
        expect(xrayIpv6Mode(Ipv6Mode.tunnel), Ipv6Mode.block);
      },
    );
  });

  group('whether the family is carried inside the tunnel', () {
    const dualStack = '10.8.1.2, fd12:3456:789a::a08:102';

    test('only through the tunnel with an address of its own is', () {
      expect(
        carriesIpv6InsideTheTunnel(
          _client(clientIp: dualStack),
          Ipv6Mode.tunnel,
        ),
        isTrue,
      );
      expect(
        carriesIpv6InsideTheTunnel(
          _client(clientIp: dualStack),
          Ipv6Mode.block,
        ),
        isFalse,
        reason: 'blocked keeps the route but drops the address',
      );
      expect(
        carriesIpv6InsideTheTunnel(
          _client(clientIp: dualStack),
          Ipv6Mode.bypass,
        ),
        isFalse,
      );
    });

    test('through the tunnel with no address issued is not carried', () {
      expect(carriesIpv6InsideTheTunnel(_client(), Ipv6Mode.tunnel), isFalse);
    });

    test('a config that routes the family in itself is carried', () {
      final split = {
        ..._client(clientIp: dualStack),
        'allowed_ips': ['10.0.0.0/8', '::/0'],
      };

      expect(carriesIpv6InsideTheTunnel(split, Ipv6Mode.bypass), isTrue);
    });
  });

  group('reading an address out of the line it lives on', () {
    test('a second entry of the family is what counts', () {
      expect(carriesIpv6Address('10.8.1.2, fd12::a08:102'), isTrue);
      expect(carriesIpv6Address('10.8.1.2'), isFalse);
      expect(carriesIpv6Address(null), isFalse);
    });

    test('a prefix on the entry changes nothing', () {
      expect(carriesIpv6Address('10.8.1.2/32, fd12::a08:102/128'), isTrue);
    });
  });

  group('the mode read back off the routes a session carries', () {
    test('each shaped config reads back as its mode', () {
      const dualStack = '10.8.1.2, fd12:3456:789a::a08:102';
      for (final mode in Ipv6Mode.values) {
        expect(
          ipv6ModeOfRoutes(withIpv6Mode(_client(clientIp: dualStack), mode)),
          mode,
          reason: mode.name,
        );
      }
    });

    test('through the tunnel with no address reads as blocked', () {
      expect(
        ipv6ModeOfRoutes(withIpv6Mode(_client(), Ipv6Mode.tunnel)),
        Ipv6Mode.block,
      );
    });

    test('a split of its own is read as it is, not as the setting', () {
      final split = {
        ..._client(),
        'allowed_ips': ['10.0.0.0/8'],
      };

      expect(
        ipv6ModeOfRoutes(withIpv6Mode(split, Ipv6Mode.block)),
        Ipv6Mode.bypass,
      );
      expect(namesOwnRoutes(split), isTrue);
      expect(namesOwnRoutes(_client()), isFalse);
    });

    test('a config naming no routes says nothing', () {
      expect(
        ipv6ModeOfRoutes({..._client(), 'allowed_ips': <String>[]}),
        isNull,
      );
    });
  });
}
