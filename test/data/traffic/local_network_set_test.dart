import 'package:verqis_client/core/ip/local_networks.dart';
import 'package:verqis_client/core/ip/subnet.dart';
import 'package:verqis_client/data/config/tunnel_subnets.dart';
import 'package:verqis_client/data/traffic/local_network_set.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the local network set', () {
    test('is the built-in ranges and the named ones once each', () {
      expect(
        localNetworkSet(
          TrafficPolicy(extraLocalNetworks: ['100.64.5.0/24', '10.0.0.0/8']),
        ),
        [...localNetworkPrefixes, '100.64.5.0/24'],
      );
    });

    test('leaves out a named network that takes a share of the internet', () {
      expect(
        localNetworkSet(
          TrafficPolicy(
            extraLocalNetworks: ['0.0.0.0/0', '::/0', '100.64.5.0/24'],
          ),
        ),
        [...localNetworkPrefixes, '100.64.5.0/24'],
      );
    });
  });

  group('only the connected subnets', () {
    test('narrow the private ranges and nothing named by hand', () {
      final policy = TrafficPolicy(
        localNetworksConnectedOnly: true,
        extraLocalNetworks: ['100.64.5.0/24'],
      );

      expect(LocalNetworkParts.of(policy).connected, connectedOnlyPrefixes);
      expect(LocalNetworkParts.of(policy).fixed, [
        for (final prefix in localNetworkPrefixes)
          if (!connectedOnlyPrefixes.contains(prefix)) prefix,
        '100.64.5.0/24',
      ]);
    });

    test('narrow what is left of a range cut for the VPN', () {
      final LocalNetworkParts(:connected) = LocalNetworkParts.of(
        TrafficPolicy(
          localNetworksConnectedOnly: true,
          localNetworksInTunnel: ['10.20.0.0/16'],
        ),
      );

      expect(
        connected.where((prefix) => cidrContains(prefix, '10.21.3.4')),
        hasLength(1),
      );
      expect(
        connected.where((prefix) => cidrContains(prefix, '10.20.3.4')),
        isEmpty,
      );
    });

    test('switched off narrow nothing', () {
      final policy = TrafficPolicy();

      expect(LocalNetworkParts.of(policy).connected, isEmpty);
      expect(LocalNetworkParts.of(policy).fixed, localNetworkSet(policy));
    });
  });

  group('a network behind a gateway', () {
    const route = LocalNetworkRoute(
      network: '10.50.0.0/16',
      gateway: '192.168.10.1',
    );

    test('joins the set but is left to the platform, never narrowed', () {
      final policy = TrafficPolicy(
        localNetworksConnectedOnly: true,
        localNetworkRoutes: [route],
      );

      expect(localNetworkSet(policy), contains('10.50.0.0/16'));
      expect(LocalNetworkParts.of(policy).behindGateways, ['10.50.0.0/16']);
      expect(
        LocalNetworkParts.of(policy).fixed,
        isNot(contains('10.50.0.0/16')),
      );
      expect(
        LocalNetworkParts.of(policy).connected,
        isNot(contains('10.50.0.0/16')),
      );
    });

    test(
      'keeps its gateway for what is left once a part goes through the VPN',
      () {
        final policy = TrafficPolicy(
          localNetworksConnectedOnly: true,
          localNetworkRoutes: [route],
          localNetworksInTunnel: ['10.50.1.0/24'],
        );
        final routes = LocalNetworkParts.of(policy).routes;
        final pieces = [for (final piece in routes) piece.network];

        expect(routes.map((piece) => piece.gateway).toSet(), {'192.168.10.1'});
        expect(
          pieces.where((piece) => cidrContains(piece, '10.50.1.4')),
          isEmpty,
        );
        expect(
          pieces.where((piece) => cidrContains(piece, '10.50.2.4')),
          hasLength(1),
        );
        expect(LocalNetworkParts.of(policy).behindGateways, pieces);
        expect(localNetworkSet(policy), containsAll(pieces));
        expect(
          LocalNetworkParts.of(policy).fixed,
          isNot(contains(pieces.first)),
        );
        expect(
          LocalNetworkParts.of(policy).connected,
          isNot(contains(pieces.first)),
        );
      },
    );

    test('goes past the VPN until all of it is sent through', () {
      const office = LocalNetworkRoute(
        network: '10.50.0.0/16',
        gateway: '192.168.10.1',
      );
      final part = TrafficPolicy(
        localNetworkRoutes: [office],
        localNetworksInTunnel: ['10.50.1.0/25'],
      );
      final whole = part.copyWith(localNetworksInTunnel: ['10.50.0.0/16']);

      expect(localNetworkRoutesPastVpn(part), const [office]);
      expect(localNetworkRoutesPastVpn(whole), isEmpty);
    });

    group('without a gateway', () {
      const office = LocalNetworkRoute(
        network: '10.50.1.0/24',
        gateway: '192.168.10.1',
      );

      test('is named whole when nothing of it goes through the VPN', () {
        final policy = TrafficPolicy(localNetworkRoutes: [office]);

        expect(unreachableLocalNetworkParts(policy, const [office]), {
          office: ['10.50.1.0/24'],
        });
      });

      test('names the part the platform judged once a part goes through the '
          'VPN', () {
        final policy = TrafficPolicy(
          localNetworkRoutes: [office],
          localNetworksInTunnel: ['10.50.1.0/25'],
        );
        final judged = LocalNetworkParts.of(policy).routes;

        expect(judged, const [
          LocalNetworkRoute(network: '10.50.1.128/25', gateway: '192.168.10.1'),
        ]);
        expect(unreachableLocalNetworkParts(policy, judged), {
          office: ['10.50.1.128/25'],
        });
      });

      test('is nothing once the gateway is found', () {
        final policy = TrafficPolicy(
          localNetworkRoutes: [office],
          localNetworksInTunnel: ['10.50.1.0/25'],
        );

        expect(unreachableLocalNetworkParts(policy, const []), isEmpty);
      });

      test('is told apart from a route over it through another gateway', () {
        const wide = LocalNetworkRoute(
          network: '10.50.0.0/16',
          gateway: '192.168.20.1',
        );
        final policy = TrafficPolicy(localNetworkRoutes: [wide, office]);

        expect(unreachableLocalNetworkParts(policy, const [office]), {
          office: ['10.50.1.0/24'],
        });
        expect(unreachableLocalNetworkParts(policy, const [wide]), {
          wide: ['10.50.0.0/16'],
        });
      });
    });

    test('is refused with a gateway it would have to reach through itself', () {
      expect(
        localNetworkRouteRefusal('10.50.0.0/16', '10.50.0.1', const []),
        LocalNetworkRefusal.gatewayInside,
      );
      expect(
        localNetworkRouteRefusal('10.50.0.0/16', 'fe80::1', const []),
        LocalNetworkRefusal.notAGateway,
      );
      expect(
        localNetworkRouteRefusal('10.50.0.0/16', 'router', const []),
        LocalNetworkRefusal.notAGateway,
      );
      expect(
        localNetworkRouteRefusal('10.0.0.0/7', '192.168.10.1', const []),
        LocalNetworkRefusal.tooWide,
      );
      expect(
        localNetworkRouteRefusal('10.50.0.9/16', '192.168.10.2', const [route]),
        LocalNetworkRefusal.alreadyRouted,
      );
      expect(
        localNetworkRouteRefusal('10.50.0.0/16', '192.168.10.1', const []),
        isNull,
      );
    });

    group('through a link-local gateway', () {
      test('names the adapter by name or index after %', () {
        expect(
          acceptedLocalNetworkRoutes(const [
            LocalNetworkRoute(network: 'fd42:20::/64', gateway: 'fe80::1'),
            LocalNetworkRoute(
              network: 'fd42:21::/64',
              gateway: ' FE80::1%Ethernet 2 ',
            ),
            LocalNetworkRoute(network: 'fd42:22::/64', gateway: 'fe80::1%12'),
          ]),
          const [
            LocalNetworkRoute(network: 'fd42:20::/64', gateway: 'fe80::1'),
            LocalNetworkRoute(
              network: 'fd42:21::/64',
              gateway: 'fe80::1%Ethernet 2',
            ),
            LocalNetworkRoute(network: 'fd42:22::/64', gateway: 'fe80::1%12'),
          ],
        );
      });

      test('is refused with an adapter anywhere else', () {
        for (final gateway in [
          'fe80::1%',
          'fe80::1%a%b',
          '2001:db8::1%Ethernet',
          '192.168.10.1%Ethernet',
        ]) {
          final network = gateway.contains('.') ? '10.50.0.0/16' : 'fd42::/64';
          expect(
            localNetworkRouteRefusal(network, gateway, const []),
            LocalNetworkRefusal.notAGateway,
            reason: gateway,
          );
        }
      });

      test('is matched to what the platform names, adapter included', () {
        const office = LocalNetworkRoute(
          network: 'fd42:20::/64',
          gateway: 'fe80::1%Ethernet',
        );
        final policy = TrafficPolicy(localNetworkRoutes: [office]);

        expect(unreachableLocalNetworkParts(policy, const [office]), {
          office: ['fd42:20::/64'],
        });
      });

      test('without an adapter is told apart from one with it', () {
        expect(gatewayWithoutAdapter('fe80::1'), isTrue);
        expect(gatewayWithoutAdapter('fe80::1%Ethernet'), isFalse);
        expect(gatewayWithoutAdapter('fd42::1'), isFalse);
        expect(gatewayWithoutAdapter('192.168.10.1'), isFalse);
      });
    });
  });

  group('a local network sent through the VPN', () {
    test('is taken out of the set, and only it', () {
      final set = localNetworkSet(
        TrafficPolicy(localNetworksInTunnel: ['10.20.0.0/16']),
      );

      expect(set.where((prefix) => cidrContains(prefix, '10.20.3.4')), isEmpty);
      expect(
        set.where((prefix) => cidrContains(prefix, '10.21.3.4')),
        hasLength(1),
      );
      expect(set, contains('192.168.0.0/16'));
    });

    test('may cut a network named local by hand', () {
      final set = localNetworkSet(
        TrafficPolicy(
          extraLocalNetworks: ['100.64.5.0/24'],
          localNetworksInTunnel: ['100.64.5.128/25'],
        ),
      );

      expect(set, contains('100.64.5.0/25'));
      expect(set, isNot(contains('100.64.5.0/24')));
    });

    test('is taken when it lies inside a local network', () {
      expect(
        localNetworkInTunnelRefusal('10.20.0.0/16', const [], const []),
        isNull,
      );
      expect(
        localNetworkInTunnelRefusal('10.0.0.0/8', const [], const []),
        isNull,
      );
      expect(
        localNetworkInTunnelRefusal('100.64.5.0/26', const [
          '100.64.5.0/24',
        ], const []),
        isNull,
      );
    });

    test('is refused outside every local network', () {
      for (final cidr in ['8.8.8.0/24', '100.64.5.0/24', '2001:db8::/32']) {
        expect(
          localNetworkInTunnelRefusal(cidr, const [], const []),
          LocalNetworkRefusal.notLocal,
          reason: cidr,
        );
      }
    });

    test('is refused when it is not a subnet', () {
      expect(
        localNetworkInTunnelRefusal('office', const [], const []),
        LocalNetworkRefusal.notASubnet,
      );
    });

    test('is refused inside one already sent through the VPN', () {
      expect(
        localNetworkInTunnelRefusal('10.20.5.0/24', const [], const [
          '10.20.0.0/16',
        ]),
        LocalNetworkRefusal.alreadyInTunnel,
      );
    });

    test('a stored one outside the local networks is dropped', () {
      expect(
        acceptedLocalNetworksInTunnel([
          '10.20.0.0/16',
          '8.8.8.0/24',
          'office',
        ], const []),
        ['10.20.0.0/16'],
      );
    });
  });

  group('a network offered as local', () {
    test('is taken when it is a subnet nothing holds yet', () {
      expect(extraLocalNetworkRefusal('100.64.5.7/24', const []), isNull);
      expect(extraLocalNetworkRefusal('2001:db8:5::/48', const []), isNull);
    });

    test('is refused when it is not a subnet', () {
      expect(
        extraLocalNetworkRefusal('office', const []),
        LocalNetworkRefusal.notASubnet,
      );
    });

    test('is refused when it takes a share of the internet', () {
      for (final cidr in ['0.0.0.0/0', '64.0.0.0/7', '2000::/3']) {
        expect(
          extraLocalNetworkRefusal(cidr, const []),
          LocalNetworkRefusal.tooWide,
          reason: cidr,
        );
      }
    });

    test('is refused inside a range already held', () {
      expect(
        extraLocalNetworkRefusal('192.168.7.0/24', const []),
        LocalNetworkRefusal.alreadyLocal,
      );
      expect(
        extraLocalNetworkRefusal('100.64.5.128/25', const ['100.64.5.0/24']),
        LocalNetworkRefusal.alreadyLocal,
      );
    });

    test('wider than a range held is not refused for it', () {
      expect(
        extraLocalNetworkRefusal('100.64.0.0/16', const ['100.64.5.0/24']),
        isNull,
      );
    });
  });

  group('networks pasted at once', () {
    test('are taken one by one, each against the ones before it', () {
      final typed = takeTypedLocalNetworks(
        '100.64.5.7/24, 198.18.0.0/15;100.64.5.0/25\n2001:db8:5::/48',
        const [],
        extraLocalNetworkRefusal,
      );

      expect(typed.taken, [
        '100.64.5.0/24',
        '198.18.0.0/15',
        '2001:db8:5::/48',
      ]);
      expect(typed.rest, '100.64.5.0/25');
      expect(typed.refusal, LocalNetworkRefusal.alreadyLocal);
    });

    test('keep every refused one typed, with the first reason', () {
      final typed = takeTypedLocalNetworks(
        'office 0.0.0.0/1 100.64.5.0/24',
        const [],
        extraLocalNetworkRefusal,
      );

      expect(typed.taken, ['100.64.5.0/24']);
      expect(typed.rest, 'office, 0.0.0.0/1');
      expect(typed.refusal, LocalNetworkRefusal.notASubnet);
    });

    test('are judged by the list they go into', () {
      final typed = takeTypedLocalNetworks(
        '10.20.0.0/16 10.20.5.0/24',
        const [],
        (text, held) => localNetworkInTunnelRefusal(text, const [], held),
      );

      expect(typed.taken, ['10.20.0.0/16']);
      expect(typed.refusal, LocalNetworkRefusal.alreadyInTunnel);
    });
  });

  group('the subnet of the tunnel over the network underneath', () {
    const guessed = (
      network: '10.8.1.0/24',
      origin: TunnelSubnetOrigin.guessed,
    );
    final policy = TrafficPolicy();

    test('is a clash when both are the same network', () {
      final clash = subnetClash(policy, '10.8.1.0/24', [guessed]);

      expect(clash?.local, '10.8.1.0/24');
      expect(clash?.tunnel, guessed);
      expect(clash?.inTunnel, ['10.8.1.0/24']);
    });

    test('sends the narrower of the two through the VPN', () {
      expect(subnetClash(policy, '10.8.0.0/16', [guessed])?.inTunnel, [
        '10.8.1.0/24',
      ]);
      const wide = (network: '10.0.0.0/8', origin: TunnelSubnetOrigin.server);
      expect(subnetClash(policy, '10.8.1.0/24', [wide])?.inTunnel, [
        '10.8.1.0/24',
      ]);
    });

    test('is found past the start of the network sent through the VPN', () {
      const upper = (
        network: '10.8.1.128/25',
        origin: TunnelSubnetOrigin.server,
      );
      final firstQuarter = TrafficPolicy(
        localNetworksInTunnel: ['10.8.1.0/26'],
      );

      expect(subnetClash(firstQuarter, '10.8.1.0/24', [upper])?.inTunnel, [
        '10.8.1.128/25',
      ]);
      expect(subnetClash(firstQuarter, '10.8.1.0/24', [guessed])?.inTunnel, [
        '10.8.1.64/26',
        '10.8.1.128/25',
      ]);
    });

    test('is none once the whole overlap goes through the VPN', () {
      const upper = (
        network: '10.8.1.128/25',
        origin: TunnelSubnetOrigin.server,
      );
      final sent = TrafficPolicy(
        localNetworksInTunnel: ['10.8.1.0/26', '10.8.1.128/25'],
      );

      expect(subnetClash(sent, '10.8.1.0/24', [upper]), isNull);
    });

    test('names the subnet that overlaps, with where it came from', () {
      const declared = (
        network: 'fd00::/64',
        origin: TunnelSubnetOrigin.declared,
      );
      expect(
        subnetClash(policy, '10.8.1.7/24', [declared, guessed])?.tunnel,
        guessed,
      );
    });

    test('is none for networks that do not meet', () {
      expect(subnetClash(policy, '192.168.1.0/24', [guessed]), isNull);
      expect(subnetClash(policy, '10.8.2.0/24', [guessed]), isNull);
    });

    test('is none where the network underneath is not known', () {
      expect(subnetClash(policy, null, [guessed]), isNull);
      expect(subnetClash(policy, 'not a subnet', [guessed]), isNull);
    });

    test('is none for a network the bypass does not take', () {
      final sent = TrafficPolicy(localNetworksInTunnel: ['10.8.0.0/16']);

      expect(subnetClash(sent, '10.8.1.0/24', [guessed]), isNull);
    });
  });
}
