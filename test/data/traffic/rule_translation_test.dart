import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/ip/local_networks.dart';
import 'package:verqis_client/core/ip/subnet.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/data/traffic/local_network_set.dart';
import 'package:verqis_client/data/traffic/rule_translation.dart';
import 'package:verqis_client/domain/traffic/dpi_service.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/domain/traffic/telegram_endpoints.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficRule _ip(String value, RuleDirection direction) =>
    TrafficRule(kind: RuleKind.ip, value: value, direction: direction);

void main() {
  _bypassGroup();
  _servicesGroup();
  _ipv6TunnelGroup();

  ({int mode, List<String> addresses}) sites(
    TrafficPolicy policy, {
    VpnProtocol protocol = VpnProtocol.awg,
    bool routesNames = false,
    bool bypassLocalNetwork = false,
    List<String> resolvers = const [],
    List<String> held = const [],
  }) => splitTunnelSites(
    policy,
    protocol: protocol,
    routesNames: routesNames,
    localNetwork: bypassLocalNetwork ? LocalNetworkParts.of(policy) : null,
    resolvers: resolvers,
    held: held,
  );

  group('addresses in the tunnel config', () {
    test('a policy that is off writes the mode that means off', () {
      final result = sites(
        TrafficPolicy(rules: [_ip('198.51.100.0/24', RuleDirection.tunnel)]),
      );

      expect(result.mode, SplitTunnelKeys.disabled);
      expect(result.addresses, isEmpty);
    });

    test('everything past the tunnel except the listed addresses', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [
            _ip('198.51.100.0/24', RuleDirection.tunnel),
            _ip('192.0.2.7', RuleDirection.bypass),
          ],
        ),
      );

      expect(result.mode, SplitTunnelKeys.include);
      expect(result.addresses, ['198.51.100.0/24']);
    });

    // Android's `addRoute` refuses a prefix with host bits, the desktop masks it.
    test('a prefix with host bits in it reaches the tunnel masked', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_ip('192.168.1.5/16', RuleDirection.tunnel)],
        ),
      );

      expect(result.addresses, ['192.168.0.0/16']);
    });

    // AmneziaDNS stands on a private address.
    test('an including list carries the private resolver of the session', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_ip('198.51.100.0/24', RuleDirection.tunnel)],
        ),
        resolvers: const ['172.29.172.254', '1.0.0.1'],
        held: const ['172.29.172.254'],
      );

      expect(result.mode, SplitTunnelKeys.include);
      expect(result.addresses, contains('172.29.172.254/32'));
      expect(result.addresses, isNot(contains('1.0.0.1/32')));
    });

    test('an including list leaves a resolver of the home network out', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_ip('198.51.100.0/24', RuleDirection.tunnel)],
        ),
        resolvers: const ['192.168.1.2'],
      );

      expect(result.addresses, isNot(contains('192.168.1.2/32')));
    });

    test('an including list carries every resolver when DNS stays inside', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_ip('198.51.100.0/24', RuleDirection.tunnel)],
          tunnelOnlyDns: true,
        ),
        resolvers: const ['172.29.172.254', '1.0.0.1'],
      );

      expect(
        result.addresses,
        containsAll(['172.29.172.254/32', '1.0.0.1/32']),
      );
    });

    test('everything through the tunnel except the listed addresses', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _ip('198.51.100.0/24', RuleDirection.bypass),
            _ip('192.0.2.7', RuleDirection.tunnel),
          ],
        ),
      );

      expect(result.mode, SplitTunnelKeys.exclude);
      expect(result.addresses, contains('198.51.100.0/24'));
      expect(result.addresses, isNot(contains('192.0.2.7/32')));
    });

    test('the server is an address like any other', () {
      final excluding = sites(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_ip('198.51.100.0/24', RuleDirection.bypass)],
        ),
      );
      expect(excluding.addresses, ['198.51.100.0/24']);

      final including = sites(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [
            _ip('203.0.113.0/24', RuleDirection.tunnel),
            _ip('198.51.100.0/24', RuleDirection.tunnel),
          ],
        ),
      );
      expect(
        including.addresses,
        containsAll(['203.0.113.0/24', '198.51.100.0/24']),
      );
    });

    test('an include list that came out empty excludes nothing', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_ip('198.51.100.0/24', RuleDirection.bypass)],
        ),
      );

      expect(result.mode, SplitTunnelKeys.exclude);
    });

    test('a name and a zone contribute nothing: both are decided by name', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            const TrafficRule(
              kind: RuleKind.domain,
              value: 'example.ru',
              direction: RuleDirection.bypass,
            ),
            const TrafficRule(
              kind: RuleKind.zone,
              value: 'example.org',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
        routesNames: true,
      );

      expect(result.mode, SplitTunnelKeys.exclude);
      expect(result.addresses, isEmpty);
    });

    // Off, the service would read «everything through the tunnel» (#3375).
    test('names alone into the tunnel under an open default still include', () {
      for (final kind in [RuleKind.zone, RuleKind.geoip]) {
        final result = sites(
          TrafficPolicy(
            rulesEnabled: true,
            defaultDirection: RuleDirection.bypass,
            rules: [
              TrafficRule(
                kind: kind,
                value: 'ru',
                direction: RuleDirection.tunnel,
              ),
            ],
          ),
          routesNames: true,
        );

        expect(result.mode, SplitTunnelKeys.include, reason: kind.name);
        expect(result.addresses, isEmpty, reason: kind.name);
      }
    });

    test('a country contributes nothing to the interface list', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            const TrafficRule(
              kind: RuleKind.geoip,
              value: 'ru',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
      );

      expect(result.mode, SplitTunnelKeys.exclude);
      expect(result.addresses, isEmpty);
    });

    test('rules that are on and list nothing still state the list', () {
      final policy = TrafficPolicy(rulesEnabled: true);

      expect(sites(policy).mode, SplitTunnelKeys.exclude);
      expect(sites(policy).addresses, isEmpty);
      expect(
        sites(policy, protocol: VpnProtocol.openVpn).mode,
        SplitTunnelKeys.disabled,
        reason: 'only the WireGuard family lays its routes from the list',
      );
    });

    test('a disabled rule is not a rule', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [
            _ip(
              '198.51.100.0/24',
              RuleDirection.tunnel,
            ).copyWith(enabled: false),
          ],
        ),
      );

      expect(result.mode, SplitTunnelKeys.exclude);
    });
  });

  group('the local network', () {
    test('goes out of the tunnel without a single rule being written', () {
      final result = sites(TrafficPolicy(), bypassLocalNetwork: true);

      expect(result.mode, SplitTunnelKeys.exclude);
      expect(result.addresses, containsAll(['192.168.0.0/16', '10.0.0.0/8']));
    });

    test('joins the addresses a policy already sends past the tunnel', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_ip('198.51.100.0/24', RuleDirection.bypass)],
        ),
        bypassLocalNetwork: true,
      );

      expect(result.mode, SplitTunnelKeys.exclude);
      expect(result.addresses, contains('198.51.100.0/24'));
      expect(result.addresses, contains('192.168.0.0/16'));
    });

    test('adds nothing when everything is outside the tunnel already', () {
      final result = sites(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_ip('198.51.100.0/24', RuleDirection.tunnel)],
        ),
        bypassLocalNetwork: true,
      );

      expect(result.mode, SplitTunnelKeys.include);
      expect(result.addresses, ['198.51.100.0/24']);
    });

    test('takes the networks named by hand along', () {
      final result = sites(
        TrafficPolicy(extraLocalNetworks: ['100.64.5.0/24']),
        bypassLocalNetwork: true,
      );

      expect(result.addresses, containsAll(['100.64.5.0/24', '10.0.0.0/8']));
    });

    test('tells the desktop service the set it routed', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(extraLocalNetworks: ['100.64.5.0/24']),
        protocol: VpnProtocol.awg,
        onDesktop: true,
        bypassLocalNetwork: true,
      );

      expect(config[SplitTunnelKeys.localNetworks], [
        ...localNetworkPrefixes,
        '100.64.5.0/24',
      ]);
    });

    test('hands the platform the ranges to narrow, and routes none of them '
        'whole', () {
      final policy = TrafficPolicy(localNetworksConnectedOnly: true);
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: true,
        bypassLocalNetwork: true,
      );

      expect(
        config[SplitTunnelKeys.connectedLocalNetworks],
        connectedOnlyPrefixes,
      );
      expect(config[SplitTunnelKeys.localNetworks], localNetworkPrefixes);
      expect(
        sites(policy, bypassLocalNetwork: true).addresses,
        isNot(contains('10.0.0.0/8')),
      );
      expect(
        sites(policy, bypassLocalNetwork: true).addresses,
        contains('224.0.0.0/24'),
      );
    });

    test('tells the desktop service which gateway a network is behind', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(
          localNetworkRoutes: [
            LocalNetworkRoute(network: '10.50.0.0/16', gateway: '192.168.10.1'),
          ],
        ),
        protocol: VpnProtocol.awg,
        onDesktop: true,
        bypassLocalNetwork: true,
      );

      expect(config[SplitTunnelKeys.localNetworkRoutes], [
        {'network': '10.50.0.0/16', 'gateway': '192.168.10.1'},
      ]);
      expect(config[SplitTunnelKeys.localNetworks], contains('10.50.0.0/16'));
    });

    test(
      'names the gateway of each piece left of a network cut for the VPN',
      () {
        final config = applyPolicyToTunnelConfig(
          const <String, Object?>{},
          TrafficPolicy(
            localNetworkRoutes: [
              LocalNetworkRoute(
                network: '10.50.0.0/16',
                gateway: '192.168.10.1',
              ),
            ],
            localNetworksInTunnel: ['10.50.1.0/24'],
          ),
          protocol: VpnProtocol.awg,
          onDesktop: true,
          bypassLocalNetwork: true,
        );
        final routes =
            config[SplitTunnelKeys.localNetworkRoutes]!
                as List<Map<String, Object?>>;
        final pieces = [for (final route in routes) '${route['network']}'];

        expect(pieces, isNot(contains('10.50.0.0/16')));
        expect(pieces.any((piece) => cidrContains(piece, '10.50.2.4')), isTrue);
        expect(config[SplitTunnelKeys.localNetworks], containsAll(pieces));
        expect(
          routes.every((route) => route['gateway'] == '192.168.10.1'),
          isTrue,
        );
      },
    );

    test('leaves out what is sent through the VPN, on every engine', () {
      final policy = TrafficPolicy(localNetworksInTunnel: ['10.20.0.0/16']);
      final routed = sites(policy, bypassLocalNetwork: true).addresses;
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: true,
        bypassLocalNetwork: true,
      );

      final desktop = config[SplitTunnelKeys.localNetworks];
      expect(desktop, isA<List<String>>());
      for (final set in [
        routed,
        if (desktop case final List<String> set) set,
      ]) {
        expect(set.where((p) => cidrContains(p, '10.20.1.1')), isEmpty);
        expect(set.where((p) => cidrContains(p, '10.21.1.1')), hasLength(1));
      }
    });

    test('names no set while the bypass is off', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(extraLocalNetworks: ['100.64.5.0/24']),
        protocol: VpnProtocol.awg,
        onDesktop: true,
      );

      expect(config.containsKey(SplitTunnelKeys.localNetworks), isFalse);
    });

    test('the whole set is what both platforms are given', () {
      final result = sites(TrafficPolicy(), bypassLocalNetwork: true);

      expect(result.addresses, containsAll(localNetworkPrefixes));
    });
  });

  group('the name half of the policy', () {
    TrafficPolicy withNames() => TrafficPolicy(
      rulesEnabled: true,
      rules: [
        const TrafficRule(
          kind: RuleKind.zone,
          value: 'xn--p1ai',
          direction: RuleDirection.bypass,
        ),
        const TrafficRule(
          kind: RuleKind.domain,
          value: 'bank.example.ru',
          direction: RuleDirection.tunnel,
        ),
        _ip('198.51.100.0/24', RuleDirection.bypass),
      ],
    );

    Map<String, Object?> config({
      required bool onDesktop,
      bool routesNames = true,
      VpnProtocol protocol = VpnProtocol.awg,
    }) => applyPolicyToTunnelConfig(
      const {},
      withNames(),
      protocol: protocol,
      onDesktop: onDesktop,
      routesNames: routesNames,
    );

    test('the desktop resolver gets the names, the routes the address', () {
      final result = config(onDesktop: true);

      final rules =
          result[SplitTunnelKeys.domainRules]! as List<Map<String, Object?>>;
      expect(
        [for (final rule in rules) rule['kind']],
        ['zone', 'domain', 'ip'],
      );
      expect(rules.first['value'], 'xn--p1ai');
      expect(rules[1]['direction'], 'tunnel');
      expect(result[SplitTunnelKeys.defaultDirection], 'tunnel');
    });

    test('the addresses still shape the routing table on the desktop', () {
      final result = config(onDesktop: true);

      expect(result[SplitTunnelKeys.siteMode], SplitTunnelKeys.exclude);
      expect(result[SplitTunnelKeys.sites], contains('198.51.100.0/24'));
    });

    test('the classifier gets the addresses too, and the interface none', () {
      final result = config(onDesktop: false);

      final rules =
          result[SplitTunnelKeys.domainRules]! as List<Map<String, Object?>>;
      expect(rules, hasLength(3));
      expect(rules.last['kind'], 'ip');
      expect(result[SplitTunnelKeys.siteMode], SplitTunnelKeys.disabled);
      expect(result[SplitTunnelKeys.sites], isEmpty);
    });

    test('a list goes by its digest alone, to the classifier and the '
        'desktop resolver', () {
      final list = TrafficRule(
        kind: RuleKind.list,
        value: 'a' * 64,
        direction: RuleDirection.bypass,
        table: 'b' * 64,
      );
      final policy = TrafficPolicy(rulesEnabled: true, rules: [list]);

      for (final onDesktop in [false, true]) {
        final result = applyPolicyToTunnelConfig(
          const {},
          policy,
          protocol: VpnProtocol.awg,
          onDesktop: onDesktop,
          routesNames: true,
        );

        expect(
          (result[SplitTunnelKeys.domainRules] as List<Object?>?)?.single,
          {'kind': 'list', 'value': 'a' * 64, 'direction': 'bypass'},
          reason: 'desktop: $onDesktop',
        );
      }
      expect(
        nameRulesFor(
          policy,
          protocol: VpnProtocol.awg,
          routesNames: true,
          keepsRuleLists: false,
        ),
        isEmpty,
      );
      expect(
        sites(policy, routesNames: true).addresses,
        isEmpty,
        reason: 'a list holds names, never a route',
      );
    });

    test('a host that routes no names gets none of it', () {
      final result = config(onDesktop: false, routesNames: false);

      expect(result.containsKey(SplitTunnelKeys.domainRules), isFalse);
      expect(result[SplitTunnelKeys.siteMode], SplitTunnelKeys.exclude);
    });

    test('a country and a category travel to both of them', () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          const TrafficRule(
            kind: RuleKind.geoip,
            value: 'ru',
            direction: RuleDirection.bypass,
          ),
          const TrafficRule(
            kind: RuleKind.geosite,
            value: 'category-ads',
            direction: RuleDirection.bypass,
          ),
        ],
      );

      for (final onDesktop in [true, false]) {
        final result = applyPolicyToTunnelConfig(
          const {},
          policy,
          protocol: VpnProtocol.awg,
          onDesktop: onDesktop,
          routesNames: true,
        );
        final rules =
            result[SplitTunnelKeys.domainRules]! as List<Map<String, Object?>>;

        expect(rules, const [
          {'kind': 'geoip', 'value': 'ru', 'direction': 'bypass'},
          {'kind': 'geosite', 'value': 'category-ads', 'direction': 'bypass'},
        ], reason: 'desktop: $onDesktop');
      }
      expect(
        nameRulesFor(
          policy,
          protocol: VpnProtocol.awg,
          routesNames: true,
          matchesCategories: false,
        ).map((rule) => rule.kind),
        [RuleKind.geoip],
        reason: 'an older service is given no category to drop',
      );
    });

    test("a country of a provider's own table names it to both", () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          TrafficRule(
            kind: RuleKind.geoip,
            value: 'ru',
            direction: RuleDirection.bypass,
            table: 'a' * 64,
          ),
        ],
      );

      for (final onDesktop in [true, false]) {
        final result = applyPolicyToTunnelConfig(
          const {},
          policy,
          protocol: VpnProtocol.awg,
          onDesktop: onDesktop,
          routesNames: true,
        );

        expect(
          (result[SplitTunnelKeys.domainRules] as List<Object?>?)?.single,
          {
            'kind': 'geoip',
            'value': 'ru',
            'direction': 'bypass',
            'table': 'a' * 64,
          },
          reason: 'desktop: $onDesktop',
        );
      }
    });

    /// The address list is routes and cannot say «nowhere».
    test('a refused address travels with the names on the desktop', () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          _ip('198.51.100.0/24', RuleDirection.block),
          _ip('10.0.0.0/8', RuleDirection.bypass),
        ],
      );

      final result = applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: true,
        routesNames: true,
      );
      final rules =
          result[SplitTunnelKeys.domainRules]! as List<Map<String, Object?>>;

      expect(
        [for (final rule in rules) '${rule['value']} ${rule['direction']}'],
        ['198.51.100.0/24 block', '10.0.0.0/8 bypass'],
      );
      expect(result[SplitTunnelKeys.sites], contains('10.0.0.0/8'));
      expect(result[SplitTunnelKeys.sites], isNot(contains('198.51.100.0/24')));
    });

    /// The service lets the narrowest written prefix decide, and the list
    /// carries only those against the default.
    test('every address rule travels in written order on the desktop', () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          const TrafficRule(
            kind: RuleKind.geoip,
            value: 'ru',
            direction: RuleDirection.bypass,
          ),
          _ip('5.8.1.0/24', RuleDirection.tunnel),
          _ip('10.0.0.0/8', RuleDirection.bypassDpi),
          _ip('198.51.100.0/24', RuleDirection.block),
        ],
      );

      final result = applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: true,
        routesNames: true,
      );
      final rules =
          result[SplitTunnelKeys.domainRules]! as List<Map<String, Object?>>;

      expect(
        [
          for (final rule in rules)
            if (rule['kind'] == 'ip') '${rule['value']} ${rule['direction']}',
        ],
        ['5.8.1.0/24 tunnel', '10.0.0.0/8 bypass', '198.51.100.0/24 block'],
      );
      expect(result[SplitTunnelKeys.sites], ['10.0.0.0/8']);
    });

    test('a subnet with the default travels beside a wider one against it', () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          _ip('5.0.0.0/8', RuleDirection.bypass),
          _ip('5.8.0.0/16', RuleDirection.tunnel),
        ],
      );

      final result = applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: true,
        routesNames: true,
      );

      expect(result[SplitTunnelKeys.domainRules], [
        {'kind': 'ip', 'value': '5.0.0.0/8', 'direction': 'bypass'},
        {'kind': 'ip', 'value': '5.8.0.0/16', 'direction': 'tunnel'},
      ]);
      expect(result[SplitTunnelKeys.sites], ['5.0.0.0/8']);
    });

    test('subnets that all go with the default stay off the rules', () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: [_ip('5.8.0.0/16', RuleDirection.tunnel)],
      );

      final result = applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: true,
        routesNames: true,
      );

      expect(result.containsKey(SplitTunnelKeys.domainRules), isFalse);
      expect(result[SplitTunnelKeys.siteMode], SplitTunnelKeys.exclude);
    });

    test('XRay carries its names inside its own document', () {
      final result = config(onDesktop: true, protocol: VpnProtocol.xray);

      expect(result.containsKey(SplitTunnelKeys.domainRules), isFalse);
    });

    test('XRay carries its addresses there too, and not on the interface', () {
      final result = config(onDesktop: false, protocol: VpnProtocol.xray);

      expect(result.containsKey(SplitTunnelKeys.siteMode), isFalse);
      expect(result.containsKey(SplitTunnelKeys.sites), isFalse);
      expect(result[SplitTunnelKeys.appMode], SplitTunnelKeys.disabled);
      expect(result[SplitTunnelKeys.apps], isEmpty);
    });
  });

  // Mirrors `NameRouting.OwnsRoutes` in the service.
  group('whether the service takes the routes over', () {
    TrafficPolicy withName(RuleDirection direction) => TrafficPolicy(
      rulesEnabled: true,
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'xn--p1ai',
          direction: direction,
        ),
      ],
    );

    bool owns(
      TrafficPolicy policy, {
      bool onDesktop = true,
      bool routesNames = true,
      VpnProtocol protocol = VpnProtocol.awg,
      bool bypassLocalNetwork = false,
      bool bypassIpv6 = false,
    }) => serviceOwnsRoutes(
      policy,
      protocol: protocol,
      onDesktop: onDesktop,
      routesNames: routesNames,
      bypassLocalNetwork: bypassLocalNetwork,
      bypassIpv6: bypassIpv6,
    );

    test('the local network is a reason all by itself', () {
      // Without `Table = off` the tunnel's kill switch covers the exclusion.
      expect(owns(TrafficPolicy(), bypassLocalNetwork: true), isTrue);
      expect(
        owns(TrafficPolicy(), bypassLocalNetwork: true, onDesktop: false),
        isFalse,
      );
    });

    test('a family sent past the tunnel is a reason of its own', () {
      expect(owns(TrafficPolicy(), bypassIpv6: true), isTrue);
      expect(
        owns(TrafficPolicy(), bypassIpv6: true, onDesktop: false),
        isFalse,
      );
      expect(owns(TrafficPolicy()), isFalse);
    });

    test('a name pointing past the tunnel is the whole condition', () {
      expect(owns(withName(RuleDirection.bypass)), isTrue);
      expect(owns(withName(RuleDirection.tunnel)), isFalse);
    });

    test('a name into the tunnel under an open default is one too', () {
      expect(
        owns(
          withName(RuleDirection.tunnel)
              .copyWith(defaultDirection: RuleDirection.bypass),
        ),
        isTrue,
      );
    });

    test('a refused name is no reason, one past DPI is', () {
      for (final (direction, underTunnel, underBypass) in [
        (RuleDirection.block, false, false),
        (RuleDirection.tunnel, false, true),
        (RuleDirection.bypassDpi, true, true),
      ]) {
        final policy = withName(direction);

        expect(owns(policy), underTunnel, reason: direction.name);
        expect(
          owns(policy.copyWith(defaultDirection: RuleDirection.bypass)),
          underBypass,
          reason: '${direction.name} beside an open default',
        );
      }
    });

    test('an address pointing past the tunnel is not one', () {
      expect(
        owns(
          TrafficPolicy(
            rulesEnabled: true,
            rules: [_ip('198.51.100.0/24', RuleDirection.bypass)],
          ),
        ),
        isFalse,
      );
    });

    test('a rule that is switched off asks for nothing', () {
      final policy = withName(RuleDirection.bypass);
      expect(
        owns(
          policy.copyWith(
            rules: [policy.rules.single.copyWith(enabled: false)],
          ),
        ),
        isFalse,
      );
      expect(owns(policy.copyWith(rulesEnabled: false)), isFalse);
    });

    test('the classifier decides on Android, so the routes stay put', () {
      expect(owns(withName(RuleDirection.bypass), onDesktop: false), isFalse);
    });

    test('excluded programs take the routes, so their own filters stand', () {
      final excluded = TrafficPolicy(
        appsEnabled: true,
        appPaths: [r'C:\Program Files\Bank\bank.exe'],
      );
      expect(
        serviceOwnsRoutes(
          excluded,
          protocol: VpnProtocol.awg,
          onDesktop: true,
          routesNames: true,
          appEngineReady: true,
        ),
        isTrue,
      );
      expect(owns(excluded), isFalse, reason: 'the driver is not there');
    });

    test('an including list of programs keeps names off the guard', () {
      expect(
        serviceOwnsRoutes(
          TrafficPolicy(
            appsEnabled: true,
            appsMode: AppsMode.onlyListed,
            appPaths: [r'C:\Program Files\Bank\bank.exe'],
          ),
          protocol: VpnProtocol.awg,
          onDesktop: true,
          routesNames: true,
          bypassLocalNetwork: true,
          appEngineReady: true,
        ),
        isFalse,
      );
    });

    test('XRay routes names inside its core and owns nothing', () {
      expect(
        owns(withName(RuleDirection.bypass), protocol: VpnProtocol.xray),
        isFalse,
      );
    });
  });

  group('the local network where the classifier decides', () {
    test('travels as rules, because the interface carries everything', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            TrafficRule(
              kind: RuleKind.zone,
              value: 'xn--p1ai',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        bypassLocalNetwork: true,
      );

      expect(config[SplitTunnelKeys.siteMode], SplitTunnelKeys.disabled);
      expect(config[SplitTunnelKeys.localNetwork], isTrue);

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['kind'], 'kind', 'ip')
              .having((rule) => rule['value'], 'value', '192.168.0.0/16')
              .having((rule) => rule['direction'], 'direction', 'bypass'),
        ),
      );
      // The classifier matches longest-first.
      expect(rules.first['kind'], 'zone');
    });

    /// `10.0.0.0/8` is a local network on many office floors and also where this
    /// port hands out tunnel addresses.
    test('the local bypass does not take the tunnel subnet with it', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(rulesEnabled: true),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        bypassLocalNetwork: true,
        tunnelSubnets: const ['10.8.1.0/24'],
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['kind'], 'kind', 'ip')
              .having((rule) => rule['value'], 'value', '10.8.1.0/24')
              .having((rule) => rule['direction'], 'direction', 'tunnel')
              .having((rule) => rule['origin'], 'origin', 'tunnelSubnet'),
        ),
      );
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['value'], 'value', '10.0.0.0/8')
              .having((rule) => rule['direction'], 'direction', 'bypass'),
        ),
      );
    });

    /// The classifier keeps the first of two rules for one prefix.
    test('a local network of the same width as the tunnel subnet or a held '
        'resolver does not take it', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(
          rulesEnabled: true,
          localNetworkRoutes: [
            LocalNetworkRoute(network: '10.8.1.0/24', gateway: '192.168.1.1'),
            LocalNetworkRoute(network: '10.9.0.53/32', gateway: '192.168.1.1'),
          ],
        ),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        bypassLocalNetwork: true,
        tunnelSubnets: const ['10.8.1.0/24'],
        heldInTunnel: const ['10.9.0.53'],
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      for (final prefix in ['10.8.1.0/24', '10.9.0.53/32']) {
        expect(
          rules
              .where((rule) => rule['value'] == prefix)
              .map((rule) => rule['direction']),
          ['tunnel', 'bypass'],
          reason: prefix,
        );
      }
    });

    test('the desktop service is told the tunnel subnet with the bypass', () {
      Map<String, Object?> configWith({required bool bypassLocalNetwork}) =>
          applyPolicyToTunnelConfig(
            const <String, Object?>{},
            TrafficPolicy(),
            protocol: VpnProtocol.awg,
            onDesktop: true,
            bypassLocalNetwork: bypassLocalNetwork,
            tunnelSubnets: const ['10.8.1.0/24'],
          );

      expect(
        configWith(bypassLocalNetwork: true)[SplitTunnelKeys.tunnelSubnets],
        ['10.8.1.0/24'],
      );
      expect(
        configWith(bypassLocalNetwork: false),
        isNot(contains(SplitTunnelKeys.tunnelSubnets)),
      );
    });

    test('a range kept to the connected subnets reaches the classifier as '
        'such', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(rulesEnabled: true, localNetworksConnectedOnly: true),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        bypassLocalNetwork: true,
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['kind'], 'kind', connectedRuleKind)
              .having((rule) => rule['value'], 'value', '10.0.0.0/8')
              .having((rule) => rule['direction'], 'direction', 'bypass'),
        ),
      );
      expect(
        rules.where(
          (rule) => rule['kind'] == 'ip' && rule['value'] == '10.0.0.0/8',
        ),
        isEmpty,
      );
    });

    test('the local bypass leaves the resolvers of the session alone', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(rulesEnabled: true),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        bypassLocalNetwork: true,
        resolvers: const ['172.29.172.254', '1.0.0.1'],
        heldInTunnel: const ['172.29.172.254'],
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['value'], 'value', '172.29.172.254/32')
              .having((rule) => rule['direction'], 'direction', 'tunnel'),
        ),
      );
      expect(rules.where((rule) => rule['value'] == '1.0.0.1/32'), isEmpty);
      expect(config[SplitTunnelKeys.keptResolvers], ['172.29.172.254/32']);
    });

    /// The router's resolver asks an upstream these rules decide past the tunnel.
    test('the rules of the local bypass say where they come from', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(rulesEnabled: true),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        bypassLocalNetwork: true,
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['value'], 'value', '192.168.0.0/16')
              .having((rule) => rule['origin'], 'origin', 'localNetwork'),
        ),
      );
    });

    /// A Pi-hole at home is reached where the original reaches it: in the LAN.
    test('the local bypass takes a resolver of the home network with it', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(rulesEnabled: true),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        bypassLocalNetwork: true,
        resolvers: const ['192.168.1.2'],
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(rules.where((rule) => rule['value'] == '192.168.1.2/32'), isEmpty);
      expect(config[SplitTunnelKeys.keptResolvers], isEmpty);
    });

    test('a probed resolver stays inside without being asked for names', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(rulesEnabled: true),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        bypassLocalNetwork: true,
        resolvers: const ['1.1.1.1', '1.0.0.1'],
        probedResolvers: const ['172.29.172.254'],
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['value'], 'value', '172.29.172.254/32')
              .having((rule) => rule['direction'], 'direction', 'tunnel'),
        ),
      );
    });

    test('an including list carries a probed resolver', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_ip('198.51.100.0/24', RuleDirection.tunnel)],
        ),
        protocol: VpnProtocol.awg,
        onDesktop: true,
        resolvers: const ['1.1.1.1', '1.0.0.1'],
        probedResolvers: const ['172.29.172.254'],
      );

      expect(config[SplitTunnelKeys.sites], contains('172.29.172.254/32'));
    });

    test('the server answering its rule set stays inside the tunnel', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(rulesEnabled: true),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        bypassLocalNetwork: true,
        heldInTunnel: const ['10.8.1.0'],
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['value'], 'value', '10.8.1.0/32')
              .having((rule) => rule['direction'], 'direction', 'tunnel'),
        ),
      );
    });

    test('an including list carries the server answering its rule set', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_ip('198.51.100.0/24', RuleDirection.tunnel)],
        ),
        protocol: VpnProtocol.awg,
        onDesktop: true,
        heldInTunnel: const ['10.8.1.0'],
      );

      expect(config[SplitTunnelKeys.sites], contains('10.8.1.0/32'));
    });

    test('a default past the tunnel leaves the resolvers alone too', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
        ),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        resolvers: const ['172.29.172.254'],
        heldInTunnel: const ['172.29.172.254'],
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['value'], 'value', '172.29.172.254/32')
              .having((rule) => rule['direction'], 'direction', 'tunnel'),
        ),
      );
    });

    test('a public resolver is held inside when DNS stays inside', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          tunnelOnlyDns: true,
        ),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        resolvers: const ['1.0.0.1'],
      );

      final rules = (config[SplitTunnelKeys.domainRules]! as List)
          .cast<Map<String, Object?>>();
      expect(
        rules,
        contains(
          isA<Map<String, Object?>>()
              .having((rule) => rule['value'], 'value', '1.0.0.1/32')
              .having((rule) => rule['direction'], 'direction', 'tunnel'),
        ),
      );
    });

    test('nothing is said about a resolver where nothing takes it away', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(rulesEnabled: true),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        resolvers: const ['172.29.172.254'],
      );

      final rules = (config[SplitTunnelKeys.domainRules] as List? ?? const [])
          .cast<Map<String, Object?>>();
      expect(
        rules.where((rule) => rule['value'] == '172.29.172.254/32'),
        isEmpty,
      );
    });

    test('the subnet is not named where nothing would take it away', () {
      final config = applyPolicyToTunnelConfig(
        const <String, Object?>{},
        TrafficPolicy(rulesEnabled: true),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        tunnelSubnets: const ['10.8.1.0/24'],
      );

      final rules = (config[SplitTunnelKeys.domainRules] as List? ?? const [])
          .cast<Map<String, Object?>>();
      expect(rules.where((rule) => rule['value'] == '10.8.1.0/24'), isEmpty);
    });
  });

  group('the default direction of the policy', () {
    Map<String, Object?> config(
      TrafficPolicy policy, {
      bool bypassLocalNetwork = false,
      bool onDesktop = false,
      VpnProtocol protocol = VpnProtocol.awg,
    }) => applyPolicyToTunnelConfig(
      const <String, Object?>{},
      policy,
      protocol: protocol,
      onDesktop: onDesktop,
      routesNames: true,
      bypassLocalNetwork: bypassLocalNetwork,
    );

    final past = TrafficPolicy(
      rulesEnabled: true,
      defaultDirection: RuleDirection.bypass,
    );

    test('travels where the classifier decides, rule or no rule', () {
      expect(
        config(past)[SplitTunnelKeys.defaultDirection],
        'bypass',
        reason: 'the router reads an absent default as «into the tunnel»',
      );
    });

    test('does not change with the local network bypass', () {
      expect(
        config(
          past,
          bypassLocalNetwork: true,
        )[SplitTunnelKeys.defaultDirection],
        config(past)[SplitTunnelKeys.defaultDirection],
      );
    });

    test('a policy that is off keeps its default to itself', () {
      final result = config(
        TrafficPolicy(defaultDirection: RuleDirection.bypass),
        bypassLocalNetwork: true,
      );

      expect(result[SplitTunnelKeys.defaultDirection], 'tunnel');
    });

    test('is left out where the core decides the flows itself', () {
      final result = config(past, protocol: VpnProtocol.xray);

      expect(result.containsKey(SplitTunnelKeys.defaultDirection), isFalse);
    });
  });

  group('applications in the tunnel config', () {
    TrafficPolicy withApps({required AppsMode mode}) => TrafficPolicy(
      appsEnabled: true,
      appsMode: mode,
      appPackages: const ['org.mozilla.firefox'],
      appPaths: const [r'C:\Program Files\Bank\bank.exe'],
    );

    test('each platform is handed the list it can act on', () {
      final onAndroid = applyPolicyToTunnelConfig(
        const {},
        withApps(mode: AppsMode.allExceptListed),
        protocol: VpnProtocol.awg,
        onDesktop: false,
      );
      final onWindows = applyPolicyToTunnelConfig(
        const {},
        withApps(mode: AppsMode.allExceptListed),
        protocol: VpnProtocol.awg,
        onDesktop: true,
        appEngineReady: true,
      );

      expect(onAndroid[SplitTunnelKeys.apps], ['org.mozilla.firefox']);
      expect(onWindows[SplitTunnelKeys.apps], [
        r'C:\Program Files\Bank\bank.exe',
      ]);
    });

    test('a platform whose list is empty is off, whatever the other holds', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        TrafficPolicy(appsEnabled: true, appPackages: ['org.mozilla.firefox']),
        protocol: VpnProtocol.awg,
        onDesktop: true,
        appEngineReady: true,
      );

      expect(config[SplitTunnelKeys.appMode], SplitTunnelKeys.disabled);
      expect(config[SplitTunnelKeys.apps], isEmpty);
    });

    test('an empty «only these» list is no split, so all go through', () {
      final policy = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
      );

      final config = applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: false,
      );

      expect(config[SplitTunnelKeys.appMode], SplitTunnelKeys.disabled);
      expect(
        policy.sendsAppThroughTunnel('org.example.any', onDesktop: false),
        isTrue,
      );
    });

    test('the mode and the list reach the keys the service reads', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        withApps(mode: AppsMode.onlyListed),
        protocol: VpnProtocol.awg,
        onDesktop: false,
      );

      expect(config[SplitTunnelKeys.appMode], SplitTunnelKeys.include);
      expect(config[SplitTunnelKeys.apps], ['org.mozilla.firefox']);
    });

    test('strict split tunnelling is reported where its split is in force', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        withApps(mode: AppsMode.allExceptListed),
        protocol: VpnProtocol.awg,
        onDesktop: false,
      );

      expect(config[SplitTunnelKeys.strictApps], isTrue);
    });

    test('strict split tunnelling follows its own switch', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        withApps(mode: AppsMode.allExceptListed)
            .copyWith(strictSplitTunnel: false),
        protocol: VpnProtocol.awg,
        onDesktop: false,
      );

      expect(config[SplitTunnelKeys.strictApps], isFalse);
    });

    test('blocked apps travel whatever the split says, and leave its list', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        withApps(mode: AppsMode.allExceptListed).copyWith(
          appsEnabled: false,
          blockedAppPackages: ['com.example.game'],
        ),
        protocol: VpnProtocol.awg,
        onDesktop: false,
      );

      expect(config[SplitTunnelKeys.blockedApps], ['com.example.game']);
      expect(config[SplitTunnelKeys.appMode], SplitTunnelKeys.disabled);
    });

    test('a blocked app travels with its network on Android alone', () {
      final policy = TrafficPolicy(
        blockedAppPackages: ['com.example.game', 'com.example.video'],
        blockedAppNetworks: {'com.example.game': AppBlockNetwork.cellular},
      );

      final android = applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: false,
      );
      expect(android[SplitTunnelKeys.blockedAppsOn], {
        'com.example.game': 'cellular',
      });

      final ikev2 = applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: VpnProtocol.ikev2,
        onDesktop: false,
      );
      expect(ikev2.containsKey(SplitTunnelKeys.blockedAppsOn), isFalse);
    });

    test('the moment new apps are blocked from travels to an Android engine '
        'with the guard alone', () {
      final since = DateTime.utc(2026, 11, 15, 12);
      final policy = TrafficPolicy(blockNewAppsSince: since);
      Map<String, Object?> config(
        VpnProtocol protocol, {
        bool desktop = false,
      }) => applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: protocol,
        onDesktop: desktop,
      );

      expect(
        config(VpnProtocol.awg)[SplitTunnelKeys.blockNewAppsSince],
        since.millisecondsSinceEpoch,
      );
      expect(
        config(VpnProtocol.ikev2)
            .containsKey(SplitTunnelKeys.blockNewAppsSince),
        isFalse,
      );
      expect(
        config(
          VpnProtocol.awg,
          desktop: true,
        ).containsKey(SplitTunnelKeys.blockNewAppsSince),
        isFalse,
      );
    });

    test('the notices of refused apps travel to an Android engine with the '
        'guard alone', () {
      final policy = TrafficPolicy(blockedAppsNotify: true);
      Map<String, Object?> config(
        VpnProtocol protocol, {
        bool desktop = false,
      }) => applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: protocol,
        onDesktop: desktop,
      );

      expect(
        config(VpnProtocol.awg)[SplitTunnelKeys.blockedAppsNotify],
        isTrue,
      );
      expect(
        config(VpnProtocol.ikev2)
            .containsKey(SplitTunnelKeys.blockedAppsNotify),
        isFalse,
      );
      expect(
        config(
          VpnProtocol.awg,
          desktop: true,
        ).containsKey(SplitTunnelKeys.blockedAppsNotify),
        isFalse,
      );
    });

    test('a paused blocked app travels with the end of its pause', () {
      final until = DateTime.utc(2026, 11, 15, 12, 15);
      final config = applyPolicyToTunnelConfig(
        const {},
        TrafficPolicy(
          blockedAppPaths: const [r'C:\Games\game.exe', r'C:\Games\chat.exe'],
          blockedAppPauses: {r'C:\Games\game.exe': until},
        ),
        protocol: VpnProtocol.awg,
        onDesktop: true,
      );

      expect(config[SplitTunnelKeys.blockedAppsUntil], {
        r'C:\Games\game.exe': until.millisecondsSinceEpoch,
      });
    });

    test('an app a key routes that this device blocks stays blocked', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        TrafficPolicy(
          appsEnabled: true,
          appPackages: ['org.mozilla.firefox', 'com.example.game'],
          blockedAppPackages: ['com.example.game'],
        ),
        protocol: VpnProtocol.awg,
        onDesktop: false,
      );

      expect(config[SplitTunnelKeys.apps], ['org.mozilla.firefox']);
    });

    test('an Android engine without the owner guard is not told of blocked '
        'apps, the desktop service always is', () {
      final policy = TrafficPolicy(blockedAppPackages: ['com.example.game']);

      final android = applyPolicyToTunnelConfig(
        const {},
        policy,
        protocol: VpnProtocol.ikev2,
        onDesktop: false,
      );
      expect(android.containsKey(SplitTunnelKeys.blockedApps), isFalse);

      final desktop = applyPolicyToTunnelConfig(
        const {},
        TrafficPolicy(blockedAppPaths: [r'C:\Games\game.exe']),
        protocol: VpnProtocol.openVpn,
        onDesktop: true,
      );
      expect(desktop[SplitTunnelKeys.blockedApps], [r'C:\Games\game.exe']);
    });

    test('strict split tunnelling is off where no app split acts', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        TrafficPolicy(appPackages: ['org.mozilla.firefox']),
        protocol: VpnProtocol.awg,
        onDesktop: false,
      );

      expect(config[SplitTunnelKeys.strictApps], isFalse);
    });

    test('the desktop stays off while the driver is not there', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        withApps(mode: AppsMode.onlyListed),
        protocol: VpnProtocol.awg,
        onDesktop: true,
      );

      expect(config[SplitTunnelKeys.appMode], SplitTunnelKeys.disabled);
      expect(config[SplitTunnelKeys.apps], isEmpty);
    });

    test('the desktop carries the list once the driver is ready', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.allExceptListed,
          appPaths: [r'C:\Program Files\Bank\bank.exe'],
        ),
        protocol: VpnProtocol.awg,
        onDesktop: true,
        appEngineReady: true,
      );

      expect(config[SplitTunnelKeys.appMode], SplitTunnelKeys.exclude);
      expect(config[SplitTunnelKeys.apps], [r'C:\Program Files\Bank\bank.exe']);
    });

    test('an empty list is off whatever the driver says', () {
      final config = applyPolicyToTunnelConfig(
        const {},
        TrafficPolicy(appsEnabled: true, appPaths: []),
        protocol: VpnProtocol.awg,
        onDesktop: true,
        appEngineReady: true,
      );

      expect(config[SplitTunnelKeys.appMode], SplitTunnelKeys.disabled);
    });
  });

  group('an including list of programs on the desktop', () {
    const program = r'C:\Program Files\Bank\bank.exe';
    TrafficPolicy chosen({
      RuleDirection byDefault = RuleDirection.tunnel,
      List<TrafficRule> rules = const [],
    }) => TrafficPolicy(
      appsEnabled: true,
      appsMode: AppsMode.onlyListed,
      appPaths: const [program],
      rulesEnabled: true,
      defaultDirection: byDefault,
      rules: rules,
    );

    Map<String, Object?> config(
      TrafficPolicy policy, {
      VpnProtocol protocol = VpnProtocol.awg,
      bool appEngineReady = true,
    }) => applyPolicyToTunnelConfig(
      const {},
      policy,
      protocol: protocol,
      onDesktop: true,
      appEngineReady: appEngineReady,
    );

    test('the list decides only on the desktop and with the driver', () {
      expect(
        programsDecide(chosen(), onDesktop: true, appEngineReady: true),
        isTrue,
      );
      expect(
        programsDecide(chosen(), onDesktop: true, appEngineReady: false),
        isFalse,
      );
      expect(
        programsDecide(chosen(), onDesktop: false, appEngineReady: true),
        isFalse,
      );
    });

    test('the rules state only what every other program sends in', () {
      final written = config(
        chosen(rules: [_ip('198.51.100.0/24', RuleDirection.tunnel)]),
      );

      // The default is the list's, so the site list names the tunnel half.
      expect(written[SplitTunnelKeys.siteMode], SplitTunnelKeys.include);
      expect(written[SplitTunnelKeys.sites], ['198.51.100.0/24']);
    });

    test('a list of exceptions to the tunnel has nothing to say', () {
      final written = config(
        chosen(rules: [_ip('198.51.100.0/24', RuleDirection.bypass)]),
      );

      expect(written[SplitTunnelKeys.siteMode], SplitTunnelKeys.exclude);
    });

    test('an XRay session hands the service its addresses and countries', () {
      final written = config(
        chosen(
          rules: [
            _ip('198.51.100.0/24', RuleDirection.tunnel),
            _ip('5.8.0.0/16', RuleDirection.bypass),
            const TrafficRule(
              kind: RuleKind.geoip,
              value: 'ru',
              direction: RuleDirection.tunnel,
            ),
          ],
        ),
        protocol: VpnProtocol.xray,
      );

      expect(written[SplitTunnelKeys.sites], ['198.51.100.0/24']);
      expect(written[SplitTunnelKeys.domainRules], [
        {'kind': 'geoip', 'value': 'ru', 'direction': 'tunnel'},
        {'kind': 'ip', 'value': '198.51.100.0/24', 'direction': 'tunnel'},
        {'kind': 'ip', 'value': '5.8.0.0/16', 'direction': 'bypass'},
      ]);
    });

    test('an XRay session without the list keeps its rules in the core', () {
      final written = config(
        chosen(rules: [_ip('198.51.100.0/24', RuleDirection.tunnel)]),
        protocol: VpnProtocol.xray,
        appEngineReady: false,
      );

      expect(written.containsKey(SplitTunnelKeys.sites), isFalse);
    });

    test('strict split tunnelling travels with the including list', () {
      expect(config(chosen())[SplitTunnelKeys.strictApps], isTrue);
    });
  });

  group('where a bypassed name is resolved', () {
    Object? keyOf(TrafficPolicy policy) => applyPolicyToTunnelConfig(
      <String, Object?>{},
      policy,
      protocol: VpnProtocol.awg,
      onDesktop: true,
    )[SplitTunnelKeys.resolveBypassLocally];

    /// The service reads a missing key as «off».
    test('the answer is written either way', () {
      expect(keyOf(TrafficPolicy.empty), isTrue);
      expect(
        keyOf(TrafficPolicy.empty.copyWith(resolveBypassLocally: false)),
        isFalse,
      );
    });

    test('DNS kept inside the tunnel asks no name on the network', () {
      expect(keyOf(TrafficPolicy.empty.copyWith(tunnelOnlyDns: true)), isFalse);
    });

    test('the router is told whether DNS stays inside the tunnel', () {
      Object? flagOf(TrafficPolicy policy) => applyPolicyToTunnelConfig(
        <String, Object?>{},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: false,
      )[SplitTunnelKeys.tunnelOnlyDns];

      expect(flagOf(TrafficPolicy.empty), isFalse);
      expect(flagOf(TrafficPolicy.empty.copyWith(tunnelOnlyDns: true)), isTrue);
    });

    test(
      'a stalled site is moved only where the switch and the router are',
      () {
        final on = TrafficPolicy.empty.copyWith(stalledToTunnel: true);
        Object? flagOf(TrafficPolicy policy, {bool onDesktop = false}) =>
            applyPolicyToTunnelConfig(
              <String, Object?>{},
              policy,
              protocol: VpnProtocol.awg,
              onDesktop: onDesktop,
            )[SplitTunnelKeys.stalledToTunnel];

        expect(flagOf(TrafficPolicy.empty), isNull);
        expect(flagOf(on), isTrue);
        expect(flagOf(on, onDesktop: true), isNull);
      },
    );

    test('the router is told which resolvers are asked openly alone', () {
      Object? plainOf(List<String> resolvers, {bool onDesktop = false}) =>
          applyPolicyToTunnelConfig(
            <String, Object?>{},
            TrafficPolicy.empty,
            protocol: VpnProtocol.awg,
            onDesktop: onDesktop,
            resolvers: resolvers,
          )[SplitTunnelKeys.plainResolvers];
      const besideAmneziaDns = ['172.29.172.254', '1.0.0.1'];

      expect(plainOf(besideAmneziaDns), ['1.0.0.1']);
      expect(plainOf(besideAmneziaDns, onDesktop: true), isNull);
      expect(plainOf(const ['1.1.1.1', '1.0.0.1']), isNull);
      expect(plainOf(const ['172.29.172.254']), isNull);
    });

    test('the router is told whether STUN stays inside the tunnel', () {
      Object? flagOf(TrafficPolicy policy) => applyPolicyToTunnelConfig(
        <String, Object?>{},
        policy,
        protocol: VpnProtocol.awg,
        onDesktop: false,
      )[SplitTunnelKeys.stunInTunnel];

      expect(flagOf(TrafficPolicy.empty), isTrue);
      expect(
        flagOf(TrafficPolicy.empty.copyWith(stunInTunnel: false)),
        isFalse,
      );
    });
  });

  group('whether a name leaves the tunnel at all', () {
    bool leaves(TrafficPolicy policy) => namesLeaveTheTunnel(
      policy,
      protocol: VpnProtocol.awg,
      routesNames: true,
    );

    const TrafficRule zone = TrafficRule(
      kind: RuleKind.zone,
      value: 'ru',
      direction: RuleDirection.bypass,
    );
    const TrafficRule inside = TrafficRule(
      kind: RuleKind.zone,
      value: 'ru',
      direction: RuleDirection.tunnel,
    );

    test('a rule pointing past the tunnel is one way', () {
      expect(leaves(TrafficPolicy(rulesEnabled: true, rules: [zone])), isTrue);
    });

    test('a default pointing past the tunnel is the other', () {
      expect(
        leaves(
          TrafficPolicy(
            rulesEnabled: true,
            defaultDirection: RuleDirection.bypass,
            rules: [inside],
          ),
        ),
        isTrue,
      );
    });

    test('names that all stay inside leave nothing to ask elsewhere', () {
      expect(
        leaves(TrafficPolicy(rulesEnabled: true, rules: [inside])),
        isFalse,
      );
      expect(leaves(TrafficPolicy.empty), isFalse);
    });

    test('nothing of this is asked where nothing routes a name', () {
      expect(
        namesLeaveTheTunnel(
          TrafficPolicy(rulesEnabled: true, rules: [zone]),
          protocol: VpnProtocol.awg,
          routesNames: false,
        ),
        isFalse,
      );
    });
  });

  group('the resolver rules a config carries', () {
    final TrafficPolicy policy = TrafficPolicy(
      resolverRules: [
        ResolverRule(
          kind: RuleKind.zone,
          value: 'corp.example',
          resolver: '10.0.0.53',
        ),
        ResolverRule(
          kind: RuleKind.domain,
          value: 'off.example',
          resolver: '9.9.9.9',
          enabled: false,
        ),
      ],
    );

    Object? keyOf(
      TrafficPolicy policy, {
      VpnProtocol protocol = VpnProtocol.awg,
      bool onDesktop = true,
      bool routesNames = true,
    }) => applyPolicyToTunnelConfig(
      <String, Object?>{},
      policy,
      protocol: protocol,
      onDesktop: onDesktop,
      routesNames: routesNames,
    )[SplitTunnelKeys.resolverRules];

    test('the rules travel with the traffic rules switched off', () {
      expect(keyOf(policy), hasLength(1));
    });

    test('a rule that is switched off does not travel', () {
      expect((keyOf(policy)! as List).single, <String, Object?>{
        'kind': 'zone',
        'value': 'corp.example',
        'resolver': '10.0.0.53',
      });
    });

    test('nothing travels where nothing reads it', () {
      expect(keyOf(policy, protocol: VpnProtocol.xray), isNull);
      expect(keyOf(policy, routesNames: false), isNull);
      expect(keyOf(TrafficPolicy()), isNull);
    });

    test('a phone reads them as the desktop does', () {
      expect(keyOf(policy, onDesktop: false), keyOf(policy));
    });

    group('with the resolver of the network', () {
      final asking = TrafficPolicy(
        rulesEnabled: true,
        resolverRules: const [
          ResolverRule(
            kind: RuleKind.zone,
            value: 'corp.example',
            resolver: networkResolver,
          ),
        ],
      );

      test('the rule travels by its word and takes the routes', () {
        expect((keyOf(asking)! as List).single, <String, Object?>{
          'kind': 'zone',
          'value': 'corp.example',
          'resolver': 'network',
        });
        expect(
          serviceOwnsRoutes(
            asking,
            protocol: VpnProtocol.awg,
            onDesktop: true,
            routesNames: true,
          ),
          isTrue,
        );
      });

      test('its names go past the tunnel, though not under XRay', () {
        TrafficPolicy under(VpnProtocol protocol) =>
            withActingResolverDirections(
              asking,
              protocol: protocol,
              onDesktop: false,
              routesNames: true,
            );

        expect(
          directionOfName(under(VpnProtocol.awg), 'git.corp.example'),
          RuleDirection.bypass,
        );
        expect(
          directionOfName(under(VpnProtocol.xray), 'git.corp.example'),
          RuleDirection.tunnel,
        );
      });

      test('nobody is asked while DNS stays in the tunnel', () {
        expect(keyOf(asking.copyWith(tunnelOnlyDns: true)), isNull);
      });
    });
  });

  group('where the traffic of a name goes', () {
    final TrafficPolicy policy = TrafficPolicy(
      rulesEnabled: true,
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'example',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.zone,
          value: 'corp.example',
          direction: RuleDirection.tunnel,
        ),
      ],
    );

    test('the longest rule about the name wins', () {
      expect(
        directionOfName(policy, 'files.corp.example'),
        RuleDirection.tunnel,
      );
      expect(directionOfName(policy, 'www.example'), RuleDirection.bypass);
    });

    test('a name no rule is about takes the default', () {
      expect(directionOfName(policy, 'example.com'), RuleDirection.tunnel);
      expect(
        directionOfName(
          policy.copyWith(defaultDirection: RuleDirection.bypass),
          'example.com',
        ),
        RuleDirection.bypass,
      );
    });

    test('a name and a zone both beat a pattern', () {
      final withPattern = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          TrafficRule(
            kind: RuleKind.regex,
            value: r'\.example$',
            direction: RuleDirection.block,
          ),
          TrafficRule(
            kind: RuleKind.zone,
            value: 'corp.example',
            direction: RuleDirection.tunnel,
          ),
          TrafficRule(
            kind: RuleKind.domain,
            value: 'www.example',
            direction: RuleDirection.bypass,
          ),
        ],
      );

      expect(
        directionOfName(withPattern, 'files.corp.example'),
        RuleDirection.tunnel,
      );
      expect(directionOfName(withPattern, 'www.example'), RuleDirection.bypass);
      expect(directionOfName(withPattern, 'mail.example'), RuleDirection.block);
      expect(directionOfName(withPattern, 'example.com'), RuleDirection.tunnel);
    });

    test('a pattern claims a name whatever case it arrives in', () {
      final withPattern = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          TrafficRule(
            kind: RuleKind.regex,
            value: r'^.+\.googlevideo\.com$',
            direction: RuleDirection.bypass,
          ),
        ],
      );

      expect(
        directionOfName(withPattern, 'RR2.GoogleVideo.Com'),
        RuleDirection.bypass,
      );
    });

    test('a name beats the zone of the same value', () {
      final both = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          TrafficRule(
            kind: RuleKind.zone,
            value: 'ads.example',
            direction: RuleDirection.bypass,
          ),
          TrafficRule(
            kind: RuleKind.domain,
            value: 'ads.example',
            direction: RuleDirection.tunnel,
          ),
        ],
      );

      expect(directionOfName(both, 'ads.example'), RuleDirection.tunnel);
      expect(directionOfName(both, 'img.ads.example'), RuleDirection.bypass);
    });

    test('a policy that is switched off sends every name into the '
        'tunnel', () {
      final off = policy.copyWith(
        rulesEnabled: false,
        defaultDirection: RuleDirection.bypass,
      );

      expect(directionOfName(off, 'www.example'), RuleDirection.tunnel);
      expect(directionOfName(off, 'example.com'), RuleDirection.tunnel);
    });

    test('a rule that is switched off decides nothing', () {
      final off = TrafficPolicy(
        rulesEnabled: true,
        rules: [for (final rule in policy.rules) rule.copyWith(enabled: false)],
      );

      expect(directionOfName(off, 'www.example'), RuleDirection.tunnel);
    });

    test('a category decides only what no pattern does', () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: const [
          TrafficRule(
            kind: RuleKind.geosite,
            value: 'work',
            direction: RuleDirection.bypass,
          ),
          TrafficRule(
            kind: RuleKind.regex,
            value: r'^git\.',
            direction: RuleDirection.block,
          ),
        ],
      );
      RuleDirection of(String name) => directionOfName(
        policy,
        name,
        categories: (code, table, asked) =>
            code == 'work' && asked.endsWith('corp.example'),
      );

      expect(of('git.corp.example'), RuleDirection.block);
      expect(of('www.corp.example'), RuleDirection.bypass);
      expect(of('elsewhere.org'), RuleDirection.tunnel);
    });

    group('a list', () {
      final first = 'a' * 64;
      final second = 'b' * 64;
      final lists = {
        first: const RuleListIndex(
          names: {'cdn.example', 'ads.example'},
          zones: {'example', 'files.corp.example', 'other.test'},
        ),
        second: const RuleListIndex(
          names: {},
          zones: {'example', 'other.test'},
        ),
      };
      RuleListIndex? lookup(String digest) => lists[digest];
      final withLists = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          ...policy.rules,
          TrafficRule(
            kind: RuleKind.list,
            value: first,
            direction: RuleDirection.block,
          ),
          TrafficRule(
            kind: RuleKind.list,
            value: second,
            direction: RuleDirection.bypassDpi,
          ),
          const TrafficRule(
            kind: RuleKind.domain,
            value: 'ads.example',
            direction: RuleDirection.tunnel,
          ),
        ],
      );

      test('ranks its entries as names and zones written by hand', () {
        expect(
          directionOfName(withLists, 'x.cdn.example', lists: lookup),
          RuleDirection.bypass,
        );
        expect(
          directionOfName(withLists, 'cdn.example', lists: lookup),
          RuleDirection.block,
        );
        expect(
          directionOfName(withLists, 'a.files.corp.example', lists: lookup),
          RuleDirection.block,
        );
      });

      test('loses an equal value to a rule by hand and to an earlier list', () {
        expect(
          directionOfName(withLists, 'ads.example', lists: lookup),
          RuleDirection.tunnel,
        );
        expect(
          directionOfName(withLists, 'www.example', lists: lookup),
          RuleDirection.bypass,
        );
        expect(
          directionOfName(withLists, 'a.other.test', lists: lookup),
          RuleDirection.block,
        );
      });

      test('not read is said, never taken for an answer', () {
        final decision = decideName(withLists.activeRules, 'x.cdn.example');

        expect(decision.rule?.value, 'example');
        expect(decision.unknownLists, hasLength(2));
        expect(
          decideName(withLists.activeRules, 'ads.example').unknownLists,
          isEmpty,
        );
      });
    });

    /// The cases the index of the desktop service and the classifier is held to.
    test('decides as the engines do', () {
      const shared = 'server/netkit/nameindex/testdata/name_rule_cases.json';
      final cases =
          (jsonDecode(File(shared).readAsStringSync())
                  as Map<String, Object?>)['cases']!
              as List<Object?>;
      expect(cases, isNotEmpty);
      for (final entry in cases.cast<Map<String, Object?>>()) {
        final rules = [
          for (final rule
              in (entry['rules']! as List<Object?>)
                  .cast<Map<String, Object?>>())
            TrafficRule(
              kind: RuleKind.values.byName(rule['kind']! as String),
              value: rule['value']! as String,
              direction: RuleDirection.tunnel,
              flow: FlowCondition.of(
                network: enumNamed(
                  RuleNetwork.values,
                  rule['network'] as String?,
                ),
              ),
            ),
        ];
        final decided = ruleOfName(
          TrafficPolicy(rulesEnabled: true, rules: rules),
          entry['asked']! as String,
        );

        expect(
          rules.indexWhere((rule) => identical(rule, decided)),
          entry['decides'],
          reason: entry['about']! as String,
        );
      }
    });
  });

  group('where the traffic of an address goes', () {
    const country = TrafficRule(
      kind: RuleKind.geoip,
      value: 'ru',
      direction: RuleDirection.bypass,
    );
    final policy = TrafficPolicy(
      rulesEnabled: true,
      rules: [
        _ip('198.51.0.0/16', RuleDirection.bypass),
        _ip('198.51.100.0/24', RuleDirection.tunnel),
        _ip('198.51.100.0/24', RuleDirection.block),
        country,
      ],
    );

    test('the longest prefix wins, the first written on a tie', () {
      expect(
        ruleOfAddress(policy.activeRules, '198.51.100.7')?.direction,
        RuleDirection.tunnel,
      );
      expect(
        ruleOfAddress(policy.activeRules, '198.51.7.7')?.direction,
        RuleDirection.bypass,
      );
    });

    test('a prefix is asked before the country around it', () {
      expect(
        ruleOfAddress(
          policy.activeRules,
          '198.51.100.7',
          countries: {'ru'},
        )?.kind,
        RuleKind.ip,
      );
      expect(
        ruleOfAddress(policy.activeRules, '203.0.113.7', countries: {'ru'}),
        country,
      );
      expect(ruleOfAddress(policy.activeRules, '203.0.113.7'), isNull);
    });

    test('an IPv4 address written as IPv6 is matched as IPv4', () {
      expect(
        ruleOfAddress(policy.activeRules, '::ffff:198.51.100.7')?.direction,
        RuleDirection.tunnel,
      );
      expect(unmappedAddress('::ffff:198.51.100.7'), '198.51.100.7');
      expect(unmappedAddress('2001:db8::1'), '2001:db8::1');
    });

    test('a rule in a category switched off decides nothing', () {
      const work = RuleGroup(id: 'work', name: 'Work', enabled: false);
      final off = TrafficPolicy(
        rulesEnabled: true,
        groups: const [work],
        rules: [
          _ip(
            '198.51.100.0/24',
            RuleDirection.bypass,
          ).copyWith(groupId: work.id),
        ],
      );

      expect(ruleOfAddress(off.activeRules, '198.51.100.7'), isNull);
    });

    /// The cases the classifier and the routes of the desktop service are held
    /// to.
    test('decides as the engines do', () {
      const shared = 'test/data/traffic/address_rule_cases.json';
      final cases =
          (jsonDecode(File(shared).readAsStringSync())
                  as Map<String, Object?>)['cases']!
              as List<Object?>;
      expect(cases, isNotEmpty);
      for (final entry in cases.cast<Map<String, Object?>>()) {
        final rules = [
          for (final rule
              in (entry['rules']! as List<Object?>)
                  .cast<Map<String, Object?>>())
            TrafficRule(
              kind: RuleKind.values.byName(rule['kind']! as String),
              value: rule['value']! as String,
              direction: RuleDirection.values.byName(
                rule['direction']! as String,
              ),
            ),
        ];
        final asked = unmappedAddress(entry['asked']! as String)!;
        final ranges = (entry['countries']! as Map<String, Object?>)
            .cast<String, List<Object?>>();
        final policy = TrafficPolicy(
          rulesEnabled: true,
          rules: rules,
          defaultDirection: RuleDirection.values.byName(
            entry['default']! as String,
          ),
        );
        final decided = ruleOfAddress(
          policy.activeRules,
          entry['asked']! as String,
          countries: {
            for (final MapEntry(:key, :value) in ranges.entries)
              if (value.any((range) => cidrContains(range! as String, asked)))
                key,
          },
        );

        final about = entry['about']! as String;
        expect(
          rules.indexWhere((rule) => identical(rule, decided)),
          entry['decides'],
          reason: about,
        );
        expect(
          (decided?.direction ?? policy.defaultDirection).name,
          entry['goes'],
          reason: about,
        );
      }
    });
  });
}

// The fourth direction: past the tunnel with the handshake taken apart.
void _bypassGroup() {
  TrafficPolicy policyWith(RuleDirection direction) => TrafficPolicy(
    rulesEnabled: true,
    rules: [
      TrafficRule(
        kind: RuleKind.domain,
        value: 'youtube.com',
        direction: direction,
      ),
    ],
  );

  const written = DpiStrategy(tls: DpiStream(split: ['midsld']));

  Map<String, Object?> config(
    TrafficPolicy policy, {
    required bool onDesktop,
    DpiStrategy strategy = written,
  }) => applyPolicyToTunnelConfig(
    const <String, Object?>{},
    policy,
    protocol: VpnProtocol.awg,
    onDesktop: onDesktop,
    routesNames: true,
    dpiStrategy: strategy,
  );

  group('the DPI bypass in the tunnel config', () {
    test('the classifier is handed the direction as it was written', () {
      final rules =
          config(
                policyWith(RuleDirection.bypassDpi),
                onDesktop: false,
              )[SplitTunnelKeys.domainRules]!
              as List<Map<String, Object?>>;

      expect(rules.single['direction'], 'bypassDpi');
    });

    // The service reads an unknown direction as «through the tunnel».
    test('the desktop service is handed a plain bypass', () {
      final rules =
          config(
                policyWith(RuleDirection.bypassDpi),
                onDesktop: true,
              )[SplitTunnelKeys.domainRules]!
              as List<Map<String, Object?>>;

      expect(rules.single['direction'], 'bypass');
    });

    test('a session with no strategy is handed a plain bypass', () {
      final rules =
          config(
                policyWith(RuleDirection.bypassDpi),
                onDesktop: false,
                strategy: DpiStrategy.none,
              )[SplitTunnelKeys.domainRules]!
              as List<Map<String, Object?>>;

      expect(rules.single['direction'], 'bypass');
    });

    test('the strategy travels when a rule asks for it', () {
      final result = config(
        policyWith(RuleDirection.bypassDpi),
        onDesktop: false,
      );

      expect(result[DpiKeys.bypass], isA<Map<String, Object?>>());
    });

    test('and stays behind when nothing points that way', () {
      final result = config(policyWith(RuleDirection.bypass), onDesktop: false);

      expect(
        result.containsKey(DpiKeys.bypass),
        isFalse,
        reason:
            'a session with no such rule would carry a document nothing '
            'ever opens',
      );
    });

    test('and stays behind on the platform that cannot act on it', () {
      final result = config(
        policyWith(RuleDirection.bypassDpi),
        onDesktop: true,
      );

      expect(result.containsKey(DpiKeys.bypass), isFalse);
    });

    test('the address list counts it as past the tunnel', () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: [_ip('198.51.100.0/24', RuleDirection.bypassDpi)],
      );

      final result = splitTunnelSites(
        policy,
        protocol: VpnProtocol.awg,
        routesNames: false,
      );

      expect(result.mode, SplitTunnelKeys.exclude);
      expect(result.addresses, contains('198.51.100.0/24'));
    });
  });
}

void _servicesGroup() {
  group('the built-in services', () {
    Map<String, Object?> config({
      required bool onDesktop,
      Set<DpiService> services = const {DpiService.youtube, DpiService.discord},
    }) => applyPolicyToTunnelConfig(
      const {},
      TrafficPolicy(),
      protocol: VpnProtocol.awg,
      onDesktop: onDesktop,
      routesNames: true,
      services: dpiServiceStrategies(services, streamFakeAccepted: true),
    );

    test('put their names in with their own strategy named on each', () {
      final result = config(onDesktop: false);

      final rules =
          result[SplitTunnelKeys.domainRules]! as List<Map<String, Object?>>;
      final youtube = rules.firstWhere(
        (rule) => rule['value'] == 'youtube.com',
      );
      expect(youtube['direction'], RuleDirection.bypassDpi.name);
      expect(youtube['profile'], DpiService.youtube.name);
      expect(
        rules.any((rule) => rule['value'] == 'discord.media'),
        isTrue,
        reason: 'the discord names travel too',
      );
    });

    test(
      'carry a strategy document per service and the shapes of their voice',
      () {
        final result = config(onDesktop: false);

        final strategies = result[DpiKeys.strategies]! as Map<String, Object?>;
        expect(
          strategies.keys,
          containsAll([DpiService.youtube.name, DpiService.discord.name]),
        );

        final content = result[DpiKeys.content]! as List<Map<String, Object?>>;
        expect(
          content.any(
            (rule) =>
                rule[DpiKeys.contentMatch] == 'stun' &&
                rule[DpiKeys.profile] == DpiService.discord.name,
          ),
          isTrue,
          reason: 'a discord voice call is recognised by its STUN request',
        );
      },
    );

    test(
      'reach no desktop: a service is a socket-level bypass, which it has not',
      () {
        final result = config(onDesktop: true);

        final rules =
            (result[SplitTunnelKeys.domainRules]
                as List<Map<String, Object?>>?) ??
            const [];
        expect(rules.any((rule) => rule['value'] == 'youtube.com'), isFalse);
        expect(result[DpiKeys.strategies], isNull);
        expect(result[DpiKeys.content], isNull);
      },
    );

    test('none on writes no strategy document at all', () {
      final result = config(onDesktop: false, services: const {});
      expect(result[DpiKeys.strategies], isNull);
    });

    test('the telegram relay is a flag the classifier gets and the desktop does not', () {
      final onAndroid = applyPolicyToTunnelConfig(
        const {},
        TrafficPolicy(),
        protocol: VpnProtocol.awg,
        onDesktop: false,
        routesNames: true,
        telegramRelay: true,
        telegramEndpoints: const TelegramEndpoints(
          fronting: ['front.example'],
          workers: ['relay.someone.workers.dev'],
          community: ['shared.example'],
        ),
      );
      expect(onAndroid[DpiKeys.telegramRelay], isTrue);
      expect(onAndroid[DpiKeys.telegramFronting], ['front.example']);
      expect(onAndroid[DpiKeys.telegramWorkers], ['relay.someone.workers.dev']);
      expect(onAndroid[DpiKeys.telegramCommunity], ['shared.example']);

      final onDesktop = applyPolicyToTunnelConfig(
        const {},
        TrafficPolicy(),
        protocol: VpnProtocol.awg,
        onDesktop: true,
        routesNames: true,
        telegramRelay: true,
      );
      expect(onDesktop[DpiKeys.telegramRelay], isNull);
    });
  });
}

void _ipv6TunnelGroup() {
  List<Map<String, Object?>> rulesOf(Map<String, Object?> result) =>
      (result[SplitTunnelKeys.domainRules] as List<Map<String, Object?>>?) ??
      const [];

  Map<String, Object?> config(
    TrafficPolicy policy, {
    required bool onDesktop,
    bool ipv6RoutedIntoTunnel = true,
  }) => applyPolicyToTunnelConfig(
    const {},
    policy,
    protocol: VpnProtocol.awg,
    onDesktop: onDesktop,
    routesNames: true,
    ipv6RoutedIntoTunnel: ipv6RoutedIntoTunnel,
  );

  group('IPv6 routed into the tunnel', () {
    test('the classifier is given a default toward the tunnel for it', () {
      final rules = rulesOf(
        config(TrafficPolicy(rulesEnabled: true), onDesktop: false),
      );

      expect(rules.last, {
        'kind': 'ip',
        'value': '::/0',
        'direction': 'tunnel',
      });
    });

    test('nothing is injected where the family is not in the tunnel', () {
      final rules = rulesOf(
        config(
          TrafficPolicy(rulesEnabled: true),
          onDesktop: false,
          ipv6RoutedIntoTunnel: false,
        ),
      );

      expect(rules.any((rule) => rule['value'] == '::/0'), isFalse);
    });

    // The desktop routes the family by its own table under `Table = off`.
    test('the desktop is given no such rule', () {
      final rules = rulesOf(
        config(TrafficPolicy(rulesEnabled: true), onDesktop: true),
      );

      expect(rules.any((rule) => rule['value'] == '::/0'), isFalse);
    });

    test('a rule of the user wins, being matched before it', () {
      final rules = rulesOf(
        config(
          TrafficPolicy(
            rulesEnabled: true,
            rules: [_ip('::/0', RuleDirection.bypass)],
          ),
          onDesktop: false,
        ),
      );
      final family = [
        for (final rule in rules)
          if (rule['value'] == '::/0') rule,
      ];

      expect(family, hasLength(2));
      expect(family.first['direction'], 'bypass');
      expect(family.last['direction'], 'tunnel');
    });
  });
}
