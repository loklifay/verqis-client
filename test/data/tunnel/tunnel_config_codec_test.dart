import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/install/chain_stay.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/domain/server/local_session.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/connection_endpoint.dart';
import 'package:verqis_client/data/config/ikev2_import.dart';
import 'package:verqis_client/data/config/port_range_codec.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/patches/pq_psk_patch.dart';
import 'package:verqis_client/data/install/patches/warp_exit_patch.dart';
import 'package:verqis_client/data/install/warp_route.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/dpi_engine_plan.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_store.dart';
import 'package:verqis_client/data/traffic/rule_translation.dart';
import 'package:verqis_client/data/tunnel/tunnel_config_codec.dart';
import 'package:verqis_client/domain/connection/dual_path_mode.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:verqis_client/domain/settings/notification_parts.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/traffic/checked_service.dart';
import 'package:verqis_client/domain/traffic/dpi_service.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/data/config/xray_dpi.dart';
import 'package:verqis_client/data/config/xray_routing.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/domain/traffic/managed_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/domain/traffic/traffic_selector.dart';
import 'package:flutter_test/flutter_test.dart';

import '../config/config_fixtures.dart';

Map<String, Object?> _config(Result<Map<String, Object?>> result) =>
    switch (result) {
      Success(:final value) => value,
      Failure(:final failure) => fail('expected a config, got $failure'),
    };

/// An `amnezia-wireguard` container, optionally with the client's obfuscation.
Map<String, Object?> _wireGuardServerJson({
  required bool obfuscated,
  String? keepAlive,
}) {
  final client = <String, Object?>{
    'persistent_keep_alive': ?keepAlive,
    'allowed_ips': ['0.0.0.0/0', '::/0'],
    'client_ip': '10.8.1.2',
    'client_priv_key': clientPrivateKey,
    'hostName': '203.0.113.10',
    'port': 51820,
    'server_pub_key': serverPublicKey,
    if (obfuscated) ...{
      'Jc': '4',
      'Jmin': '10',
      'Jmax': '50',
      'S1': '0',
      'S2': '0',
      'H1': '1',
      'H2': '2',
      'H3': '3',
      'H4': '4',
    },
  };
  return {
    'containers': [
      {
        'container': 'amnezia-wireguard',
        'wireguard': {'last_config': jsonEncode(client)},
      },
    ],
    'defaultContainer': 'amnezia-wireguard',
    'description': 'Test server',
    'hostName': '203.0.113.10',
  };
}

/// The counters XRay documents gain on the way, an untagged outbound is uncounted.
Map<String, Object?> _counted(Map<String, Object?> document) => {
  ...document,
  'outbounds': <Map<String, Object?>>[
    {
      ...(document['outbounds']! as List).first as Map<String, Object?>,
      'tag': 'proxy',
    },
    {'protocol': 'freedom', 'tag': 'direct'},
    {
      'protocol': 'freedom',
      'tag': 'block',
      'settings': <String, Object?>{
        'firewall': <Object?>[
          {'action': 'block', 'delay': 0, 'logLevel': 'none'},
        ],
      },
    },
  ],
  'stats': <String, Object?>{},
  'policy': <String, Object?>{
    'system': <String, Object?>{
      'statsOutboundUplink': true,
      'statsOutboundDownlink': true,
    },
  },
};

void main() {
  test('the client half lands under the protocol key the service reads', () {
    final server = decodeServer(id: 'a', json: amneziaServerJson());

    final config = _config(buildTunnelConfig(server));

    expect(config['protocol'], 'awg');
    expect(config['hostName'], '203.0.113.10');
    expect(config['description'], 'Test server');
    expect(config['sessionServerId'], 'a');
    expect(config['sessionContainer'], 'amnezia-awg');
    expect(config['dns1'], '1.1.1.1');
    expect(config['config_version'], 0);

    final data = config['awg_config_data']! as Map<String, Object?>;
    expect(data['client_priv_key'], clientPrivateKey);
    expect(data['port'], 55424);
    expect(data['Jc'], '4');
  });

  test('the notification settings travel with the config', () {
    final config = _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: amneziaServerJson()),
        quietNotification: true,
        anonymousNotification: true,
        hiddenOnLockScreen: true,
      ),
    );

    expect(config['quietNotification'], isTrue);
    expect(config['anonymousNotification'], isTrue);
    expect(config['hiddenOnLockScreen'], isTrue);
  });

  test('the parts of the notification travel to Android alone, in the '
      'words its service reads', () {
    Map<String, Object?> configOn({required bool onDesktop}) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: amneziaServerJson()),
        notificationParts: const NotificationParts(
          ping: false,
          pingSeconds: 30,
          sessionTime: true,
        ),
        onDesktop: onDesktop,
      ),
    );

    expect(configOn(onDesktop: false)['notificationParts'], {
      'speed': true,
      'ping': false,
      'pingSeconds': 30,
      'sessionTime': true,
      'serverName': true,
      'protocol': true,
      'reconnect': true,
      'nextServer': false,
      'liveUpdate': false,
    });
    expect(configOn(onDesktop: true), isNot(contains('notificationParts')));
  });

  test('the server\'s country travels to Android alone, for the widget\'s '
      'flag', () {
    final server = decodeServer(
      id: 'a',
      json: amneziaServerJson(),
    ).copyWith(icon: const FlagIcon('nl'));

    Map<String, Object?> configOn({required bool onDesktop}) =>
        _config(buildTunnelConfig(server, onDesktop: onDesktop));

    expect(configOn(onDesktop: false)[ConfigKeys.sessionCountry], 'nl');
    expect(
      configOn(onDesktop: true),
      isNot(contains(ConfigKeys.sessionCountry)),
    );
  });

  test('a server with no country carries none', () {
    final config = _config(
      buildTunnelConfig(decodeServer(id: 'a', json: amneziaServerJson())),
    );

    expect(config, isNot(contains(ConfigKeys.sessionCountry)));
  });

  test(
    'a session that asked for none of them says so rather than staying silent',
    () {
      final config = _config(
        buildTunnelConfig(decodeServer(id: 'a', json: amneziaServerJson())),
      );

      expect(config['hiddenOnLockScreen'], isFalse);
    },
  );

  group('how the resolvers of the session are reached', () {
    Object? transportOf(
      TrafficPolicy policy, {
      Map<String, Object?>? serverJson,
      bool onDesktop = false,
    }) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: serverJson ?? amneziaServerJson()),
        policy: policy,
        onDesktop: onDesktop,
      ),
    )['dnsTransport'];

    test('the key is written even when nothing was chosen', () {
      expect(transportOf(TrafficPolicy.empty), 'plain');
    });

    test('the choice reaches the tunnel', () {
      expect(transportOf(TrafficPolicy(dnsTransport: DnsTransport.tls)), 'tls');
    });

    /// The phone's resolver lives in the router artifact, which has no QUIC stack.
    test('QUIC is dropped on a phone and kept on a desktop', () {
      expect(
        transportOf(TrafficPolicy(dnsTransport: DnsTransport.quic)),
        'plain',
      );
      expect(
        transportOf(
          TrafficPolicy(dnsTransport: DnsTransport.quic),
          onDesktop: true,
        ),
        'quic',
      );
    });

    test('QUIC is dropped for a session without a server on a phone', () {
      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          policy: TrafficPolicy(
            primaryDns: '9.9.9.9',
            dnsTransport: DnsTransport.quic,
          ),
        ),
      );

      expect(config['dnsTransport'], 'plain');
    });

    /// No authority certifies a private address, such as AmneziaDNS's.
    test('a resolver no certificate could name is left in the open', () {
      final json = amneziaServerJson();
      json['containers'] = [
        ...json['containers']! as List<Object?>,
        {'container': AmneziaDns.containerName},
      ];

      expect(
        transportOf(
          TrafficPolicy(dnsTransport: DnsTransport.https),
          serverJson: json,
        ),
        'plain',
      );
    });

    /// The original writes the exporting device's own resolvers into every key.
    test('a public resolver a key brought is reached the chosen way', () {
      expect(
        transportOf(TrafficPolicy(dnsTransport: DnsTransport.https)),
        'https',
      );
    });

    Object? serverResolversOf(
      TrafficPolicy policy, {
      List<String> subscription = const [],
    }) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: amneziaServerJson()),
        policy: policy,
        subscriptionResolvers: subscription,
      ),
    )[ConfigKeys.serverResolvers];

    test('a session in the open leaves the server name to the engines', () {
      expect(serverResolversOf(TrafficPolicy.empty), isNull);
    });

    test('the server name is asked of the chosen encrypted resolvers', () {
      final named = serverResolversOf(
        TrafficPolicy(dnsTransport: DnsTransport.tls),
      );

      expect(named, isNotEmpty);
      expect(named, everyElement(startsWith('tls://')));
    });

    test('the resolvers of a subscription are asked first', () {
      final named = serverResolversOf(
        TrafficPolicy(dnsTransport: DnsTransport.https),
        subscription: ['tls://9.9.9.9'],
      );

      expect((named! as List<Object?>).first, 'tls://9.9.9.9:853');
    });
  });

  group('which resolver acts and who named it', () {
    /// The fixture carries a `dns1` of its own, the way a key does.
    EffectiveResolver resolverOf(
      TrafficPolicy policy, {
      String? serverDns,
      bool runsAmneziaDns = false,
    }) {
      final json = amneziaServerJson();
      if (serverDns == null) {
        json.remove('dns1');
      } else {
        json['dns1'] = serverDns;
      }
      if (runsAmneziaDns) {
        json['containers'] = [
          ...json['containers']! as List<Object?>,
          {'container': AmneziaDns.containerName},
        ];
      }
      return effectiveResolver(decodeServer(id: 'a', json: json), policy);
    }

    test('nobody named one', () {
      final resolver = resolverOf(TrafficPolicy.empty);

      expect(resolver.address, '1.1.1.1');
      expect(resolver.source, ResolverSource.fallback);
    });

    test('the field on the screen', () {
      final resolver = resolverOf(TrafficPolicy(primaryDns: '9.9.9.9'));

      expect(resolver.address, '9.9.9.9');
      expect(resolver.source, ResolverSource.settings);
    });

    test('the resolver installed on the server', () {
      final resolver = resolverOf(
        TrafficPolicy.empty,
        serverDns: AmneziaDns.address,
        runsAmneziaDns: true,
      );

      expect(resolver.source, ResolverSource.amneziaDns);
    });

    test('a key naming it on a server the scan finds none on', () {
      final resolver = resolverOf(
        TrafficPolicy(primaryDns: '9.9.9.9'),
        serverDns: AmneziaDns.address,
      );

      expect(resolver.address, '9.9.9.9');
      expect(resolver.source, ResolverSource.settings);
    });

    test('the resolver a server runs, though its record names none', () {
      final resolver = resolverOf(TrafficPolicy.empty, runsAmneziaDns: true);

      expect(resolver.address, AmneziaDns.address);
      expect(resolver.source, ResolverSource.amneziaDns);
    });

    test('the resolver a server runs, over the address its key left', () {
      final resolver = resolverOf(
        TrafficPolicy.empty,
        serverDns: '8.8.8.8',
        runsAmneziaDns: true,
      );

      expect(resolver.source, ResolverSource.amneziaDns);
    });

    test('switched off, it is passed over even where a key names it', () {
      final policy = TrafficPolicy(primaryDns: '9.9.9.9', useAmneziaDns: false);

      expect(
        resolverOf(
          policy,
          serverDns: AmneziaDns.address,
          runsAmneziaDns: true,
        ).source,
        ResolverSource.settings,
      );
      expect(
        resolverOf(policy, serverDns: '8.8.8.8', runsAmneziaDns: true).source,
        ResolverSource.server,
      );
    });

    test('an address the key left behind, over the field', () {
      final resolver = resolverOf(
        TrafficPolicy(primaryDns: '9.9.9.9'),
        serverDns: '8.8.8.8',
      );

      expect(resolver.address, '8.8.8.8');
      expect(resolver.source, ResolverSource.server);
      expect(resolver.overrulesSettings, isTrue);
    });

    test('it is the resolver the tunnel is raised with', () {
      final server = decodeServer(
        id: 'a',
        json: amneziaServerJson()..['dns1'] = '8.8.8.8',
      );
      final policy = TrafficPolicy(primaryDns: '9.9.9.9');

      expect(
        effectiveResolver(server, policy).address,
        primaryResolverOf(server, policy),
      );
    });
  });

  group('AmneziaDNS as one of the pair a key names', () {
    for (final (:pair, :used, :switchedOff) in const [
      (
        pair: ['8.8.8.8', AmneziaDns.address],
        used: [AmneziaDns.address, '1.0.0.1'],
        switchedOff: ['8.8.8.8', ''],
      ),
      (
        pair: [AmneziaDns.address, '8.8.8.8'],
        used: [AmneziaDns.address, '8.8.8.8'],
        switchedOff: ['1.1.1.1', '8.8.8.8'],
      ),
    ]) {
      test('is asked once by its switch and not at all without it: '
          '${pair.join(', ')}', () {
        final json = amneziaServerJson()
          ..['dns1'] = pair.first
          ..['dns2'] = pair.last;
        json['containers'] = [
          ...json['containers']! as List<Object?>,
          {'container': AmneziaDns.containerName},
        ];
        final server = decodeServer(id: 'a', json: json);
        List<Object?> resolversWith({required bool amneziaDns}) {
          final config = _config(
            buildTunnelConfig(
              server,
              policy: TrafficPolicy(useAmneziaDns: amneziaDns),
            ),
          );
          return [config[ConfigKeys.dns1], config[ConfigKeys.dns2]];
        }

        expect(resolversWith(amneziaDns: true), used);
        expect(resolversWith(amneziaDns: false), switchedOff);
      });
    }

    test('stays where the settings name it', () {
      expect(
        resolversOf(
          null,
          TrafficPolicy(
            primaryDns: '9.9.9.9',
            secondaryDns: AmneziaDns.address,
            useAmneziaDns: false,
          ),
        ),
        ['9.9.9.9', AmneziaDns.address],
      );
    });
  });

  group('a session looking for the resolver of its server', () {
    Map<String, Object?> configOf({required bool seek}) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: amneziaServerJson()),
        seekAmneziaDns: seek,
      ),
    );

    test('names the address it asks and keeps the resolvers it uses', () {
      final config = configOf(seek: true);

      expect(config[ConfigKeys.probedResolvers], [AmneziaDns.address]);
      expect(config[ConfigKeys.dns1], isNot(AmneziaDns.address));
    });

    test('a session that seeks nothing names nothing', () {
      expect(
        configOf(seek: false).containsKey(ConfigKeys.probedResolvers),
        isFalse,
      );
    });
  });

  group('the resolvers the local bypass leaves in the tunnel', () {
    Map<String, Object?> configOf({
      bool runsAmneziaDns = false,
      String? serverDns,
    }) {
      final json = amneziaServerJson();
      if (serverDns == null) {
        json.remove('dns1');
      } else {
        json['dns1'] = serverDns;
      }
      json.remove('dns2');
      if (runsAmneziaDns) {
        json['containers'] = [
          ...json['containers']! as List<Object?>,
          {'container': AmneziaDns.containerName},
        ];
      }
      return _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: json),
          bypassLocalNetwork: true,
        ),
      );
    }

    test('AmneziaDNS, which exists only through the tunnel', () {
      expect(configOf(runsAmneziaDns: true)[SplitTunnelKeys.keptResolvers], [
        '${AmneziaDns.address}/32',
      ]);
    });

    test('no resolver of the home network', () {
      expect(
        configOf(serverDns: '192.168.1.2')[SplitTunnelKeys.keptResolvers],
        isEmpty,
      );
    });
  });

  group('the entrance the tunnel knocks on', () {
    Object? portOf({int? endpointPort}) {
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: amneziaServerJson()),
          endpointPort: endpointPort,
        ),
      );
      return (config['awg_config_data']! as Map<String, Object?>)['port'];
    }

    test('is the one the config carries when none is named', () {
      expect(portOf(), 55424);
    });

    test('is the one the chain named when it names one', () {
      expect(portOf(endpointPort: 20050), 20050);
    });

    // A window that did not draw the entrance must arrive at the same digest.
    test('is left out of the digest of the settings', () {
      Object? digestOf({int? endpointPort}) => _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: amneziaServerJson()),
          endpointPort: endpointPort,
        ),
      )[ConfigKeys.sessionConfigDigest];

      expect(digestOf(endpointPort: 20050), digestOf());
    });
  });

  group('what a live session is told to do with its entrance', () {
    /// The band lives in the container's patch settings, like the entrance.
    Map<String, Object?> serverWithBand(ServerPortRange? range) {
      final json = amneziaServerJson();
      final containers = json['containers']! as List<Object?>;
      final container = containers.first! as Map<String, Object?>;
      if (range != null) {
        container[storedPatchesKey] = <String, Object?>{
          ServerPatchId.portRange.wireName: encodePortRange(range),
        };
      }
      return json;
    }

    Object? hoppingOf(ServerPortRange? range) => _config(
      buildTunnelConfig(decodeServer(id: 'a', json: serverWithBand(range))),
    )[ConfigKeys.portHopping];

    test('is the band and the cadence, in seconds, and no address', () {
      final block =
          hoppingOf(
                const ServerPortRange(
                  ports: PortRange(20000, 20100),
                  hopping: PortHopping(
                    enabled: true,
                    minPeriod: Duration(seconds: 30),
                    maxPeriod: Duration(seconds: 90),
                    settleFor: Duration(seconds: 12),
                  ),
                ),
              )!
              as Map<String, Object?>;

      expect(block, {
        'from': 20000,
        'to': 20100,
        'minPeriod': 30,
        'maxPeriod': 90,
        'settleFor': 12,
      });
    });

    test('carries no address of any kind', () {
      final block =
          hoppingOf(
                const ServerPortRange(
                  ports: PortRange(20000, 20100),
                  hopping: PortHopping(enabled: true),
                ),
              )!
              as Map<String, Object?>;

      expect(block.keys, isNot(contains('hostName')));
      expect(jsonEncode(block), isNot(contains('203.0.113.10')));
    });

    test('is absent for a container with no band', () {
      expect(hoppingOf(null), isNull);
    });

    test('is absent for a band that does not hop', () {
      expect(
        hoppingOf(const ServerPortRange(ports: PortRange(20000, 20100))),
        isNull,
      );
    });
  });

  group('whom a live session asks for a post-quantum key', () {
    Object? peerOf({required bool patched}) {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      final container = server.containers.single;
      final chosen = server.withContainer(
        patched ? container.withPatch(ServerPatchId.pqPsk) : container,
      );
      return _config(buildTunnelConfig(chosen))[ConfigKeys.pqPsk];
    }

    test('the gateway of the tunnel where the server runs the peer', () {
      expect(peerOf(patched: true), {
        'address': '10.8.1.0',
        'port': PqPskPatch.port,
      });
    });

    test('nobody where it does not', () {
      expect(peerOf(patched: false), isNull);
    });
  });

  group('where the rule set of the server is fetched', () {
    Object? sitesOf({required bool marked}) {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      final container = server.containers.single;
      return _config(
        buildTunnelConfig(
          server.withContainer(
            marked
                ? container.copyWith(
                    managedRules: const ManagedRulesSource(
                      address: '10.8.1.0',
                      port: 8453,
                    ),
                  )
                : container,
          ),
          policy: TrafficPolicy(
            rulesEnabled: true,
            defaultDirection: RuleDirection.bypass,
            rules: [
              TrafficRule(
                kind: RuleKind.ip,
                value: '198.51.100.0/24',
                direction: RuleDirection.tunnel,
              ),
            ],
          ),
          onDesktop: true,
        ),
      )[SplitTunnelKeys.sites];
    }

    test('stays inside an including list', () {
      expect(sitesOf(marked: true), contains('10.8.1.0/32'));
    });

    test('adds nothing for a key without the mark', () {
      expect(sitesOf(marked: false), isNot(contains('10.8.1.0/32')));
    });
  });

  group('what a live session is told to send when it has nothing to send', () {
    Map<String, Object?>? coverOf(TrafficCover cover) {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      final covered = server.withContainer(
        server.containers.single.copyWith(cover: cover),
      );
      return _config(buildTunnelConfig(covered))[ConfigKeys.trafficCover]
          as Map<String, Object?>?;
    }

    test('is the profile in bytes and milliseconds, and where to echo off', () {
      final block = coverOf(
        const TrafficCover(
          mode: CoverMode.quiet,
          minSize: 200,
          maxSize: 900,
          minPeriod: Duration(milliseconds: 300),
          maxPeriod: Duration(milliseconds: 1200),
          quietFor: Duration(seconds: 3),
        ),
      )!;

      expect(block['mode'], 'quiet');
      expect(block['minSize'], 200);
      expect(block['maxSize'], 900);
      expect(block['minPeriod'], 300);
      expect(block['maxPeriod'], 1200);
      expect(block['quietFor'], 3000);
      // The gateway first: it belongs to the machine the session already talks to.
      expect(block['targets'], isA<List<String>>());
      expect((block['targets']! as List).first, isNot('1.1.1.1'));
    });

    test('is absent for a container nobody turned cover on for', () {
      expect(coverOf(TrafficCover.off), isNull);
    });
  });

  // Both platforms read the family as a route and an address, neither has a key.
  group('what the tunnel is told about the second family', () {
    Map<String, Object?> dataFor(
      Ipv6Mode ipv6, {
      required bool addressIssued,
      int? mtu,
    }) {
      final json = amneziaServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['awg']! as Map<String, Object?>)['last_config'] = jsonEncode({
        ...awgClientConfig(),
        if (addressIssued) 'client_ip': '10.8.1.2, fd12:3456:789a::a08:102',
      });
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: json),
          ipv6: ipv6,
          mtu: mtu,
        ),
      );
      return config['awg_config_data']! as Map<String, Object?>;
    }

    test('blocking is what a config carries today, said out loud', () {
      final data = dataFor(Ipv6Mode.block, addressIssued: false);

      expect(data['allowed_ips'], ['0.0.0.0/0', '::/0']);
      expect(data['client_ip'], '10.8.1.2');
    });

    test('past the tunnel gives the family no route to take', () {
      final data = dataFor(Ipv6Mode.bypass, addressIssued: true);

      expect(data['allowed_ips'], ['0.0.0.0/0']);
      expect(data['client_ip'], '10.8.1.2');
    });

    test('through the tunnel keeps the address the server issued', () {
      final data = dataFor(Ipv6Mode.tunnel, addressIssued: true);

      expect(data['allowed_ips'], ['0.0.0.0/0', '::/0']);
      expect(data['client_ip'], '10.8.1.2, fd12:3456:789a::a08:102');
    });

    /// The interface cannot carry IPv6 below 1280.
    test('a chosen size under the floor of the family is raised to it', () {
      final data = dataFor(Ipv6Mode.tunnel, addressIssued: true, mtu: 1000);

      expect(data['mtu'], '1280');
    });

    test('without the family the chosen size stands', () {
      final data = dataFor(Ipv6Mode.bypass, addressIssued: true, mtu: 1000);

      expect(data['mtu'], '1000');
    });

    test('blocking is the default nobody asked for', () {
      final config = _config(
        buildTunnelConfig(decodeServer(id: 'a', json: amneziaServerJson())),
      );
      final data = config['awg_config_data']! as Map<String, Object?>;

      expect(data['allowed_ips'], ['0.0.0.0/0', '::/0']);
    });

    test('XRay is told the choice, with no address to carry the family', () {
      Object? modeFor(Ipv6Mode ipv6) => _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: xrayIssuedServerJson()),
          ipv6: ipv6,
        ),
      )[ConfigKeys.ipv6Mode];

      expect(modeFor(Ipv6Mode.block), 'block');
      expect(modeFor(Ipv6Mode.bypass), 'bypass');
      expect(modeFor(Ipv6Mode.tunnel), 'block');
    });

    test('a WireGuard config carries the choice in its addresses alone', () {
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: amneziaServerJson()),
          ipv6: Ipv6Mode.bypass,
        ),
      );

      expect(config.containsKey(ConfigKeys.ipv6Mode), isFalse);
    });
  });

  // A native WireGuard config the client obfuscated keeps `protocol: wireguard`.
  group('the obfuscation flag', () {
    bool? flagOf(Map<String, Object?> json, String key) {
      final config = _config(
        buildTunnelConfig(decodeServer(id: 'a', json: json)),
      );
      return (config[key]! as Map<String, Object?>)['isObfuscationEnabled']
          as bool?;
    }

    test('an AmneziaWG container carries it', () {
      expect(flagOf(amneziaServerJson(), 'awg_config_data'), isTrue);
    });

    test('a WireGuard container with the parameters carries it', () {
      expect(
        flagOf(_wireGuardServerJson(obfuscated: true), 'wireguard_config_data'),
        isTrue,
      );
    });

    test('a plain WireGuard container does not', () {
      expect(
        flagOf(
          _wireGuardServerJson(obfuscated: false),
          'wireguard_config_data',
        ),
        isFalse,
      );
    });
  });

  group('the keepalive of the session', () {
    String? keepAliveOf(String? stored) {
      final config = _config(
        buildTunnelConfig(
          decodeServer(
            id: 'a',
            json: _wireGuardServerJson(obfuscated: false, keepAlive: stored),
          ),
        ),
      );
      return (config['wireguard_config_data']!
              as Map<String, Object?>)['persistent_keep_alive']
          as String?;
    }

    test('a config without one is given the default', () {
      for (final stored in [null, '', '0', 'off']) {
        expect(keepAliveOf(stored), '25', reason: '$stored');
      }
    });

    test('one the config names is kept', () {
      expect(keepAliveOf('40'), '40');
      expect(keepAliveOf('25-35'), '25-35');
    });
  });

  // An empty list is «everything» to wg-quick, «no route» to Android.
  group('a config that carries no allowed addresses', () {
    Object? failureOf(Map<String, Object?> client) {
      final json = amneziaServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['awg']! as Map<String, Object?>)['last_config'] = jsonEncode(
        client,
      );
      final result = buildTunnelConfig(decodeServer(id: 'a', json: json));
      return switch (result) {
        Success() => null,
        Failure(:final failure) => failure,
      };
    }

    test('an empty list is refused with a reason of its own', () {
      final client = awgClientConfig()..['allowed_ips'] = const <String>[];

      expect(
        failureOf(client),
        const ConfigFailure(ConfigFailureReason.noAllowedAddresses),
      );
    });

    test('a missing key is refused the same way', () {
      final client = awgClientConfig()..remove('allowed_ips');

      expect(
        failureOf(client),
        const ConfigFailure(ConfigFailureReason.noAllowedAddresses),
      );
    });
  });

  test('the server name is what the notification shows', () {
    final server = decodeServer(
      id: 'a',
      json: amneziaServerJson(name: 'Berlin'),
    ).copyWith(name: 'Berlin renamed');

    expect(_config(buildTunnelConfig(server))['description'], 'Berlin renamed');
  });

  test('nobody having chosen a size takes the key out of the config', () {
    // The number a config carries is the constant of the platform that issued it.
    final json = amneziaServerJson();
    expect((awgClientConfig())['mtu'], isNotNull);

    final data =
        _config(
              buildTunnelConfig(decodeServer(id: 'a', json: json)),
            )['awg_config_data']!
            as Map<String, Object?>;
    expect(data.containsKey('mtu'), isFalse);
  });

  test('dns falls back to cloudflare when the config has none', () {
    final json = amneziaServerJson()
      ..remove('dns1')
      ..remove('dns2');

    final config = _config(
      buildTunnelConfig(decodeServer(id: 'a', json: json)),
    );
    expect(config['dns1'], '1.1.1.1');
    expect(config['dns2'], '1.0.0.1');
  });

  test('a single resolver of the config is not paired with the settings', () {
    // amnezia-client#3345: the second one would not know the private names.
    final json = amneziaServerJson()
      ..['dns1'] = '10.23.0.53'
      ..remove('dns2');

    final config = _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: json),
        policy: TrafficPolicy(secondaryDns: '9.9.9.9'),
      ),
    );
    expect(config['dns1'], '10.23.0.53');
    expect(config['dns2'], '');
  });

  group('an XRay server dialled apart from the machine it is managed at', () {
    const managedAt = 'old.example';
    const dialledAt = '198.51.100.7';

    Server movedAway(Map<String, Object?> json) {
      final server = decodeServer(id: 'a', json: json..['hostName'] = managedAt)
          .copyWith(
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: 'secret',
            ),
          );
      return withEndpoint(
        server,
        const ConnectionEndpoint(host: dialledAt, ways: []),
      );
    }

    test('is resolved at the address it is dialled at', () {
      final server = movedAway(
        xrayIssuedServerJson(document: xrayDocument(host: managedAt)),
      );

      final config = _config(buildTunnelConfig(server));

      expect(server.hostName, managedAt);
      expect(config[ConfigKeys.hostName], dialledAt);
      expect(jsonEncode(config), isNot(contains(managedAt)));
      expect(jsonEncode(config), contains('www.googletagmanager.com'));
    });

    test('is so for the first server of a chain as well', () {
      final entry = movedAway(
        xrayIssuedServerJson(document: xrayDocument(host: managedAt)),
      );
      final exit = decodeServer(id: 'x', json: amneziaServerJson());
      final through = exit.withContainer(
        exit.containers.single.copyWith(
          clientEntry: const ClientEntry(
            serverId: 'a',
            container: 'amnezia-xray',
          ),
        ),
      );

      final config = _config(
        buildTunnelConfig(through, servers: [through, entry]),
      );

      final first = config[ConfigKeys.clientEntry]! as Map<String, Object?>;
      expect(first[ConfigKeys.hostName], dialledAt);
    });
  });

  test('an issued XRay config travels as the document under config', () {
    final server = decodeServer(id: 'a', json: xrayIssuedServerJson());

    final config = _config(buildTunnelConfig(server));

    expect(config['protocol'], 'xray');
    expect(config['hostName'], '203.0.113.20');

    final data = config['xray_config_data']! as Map<String, Object?>;
    expect(data['local_port'], '10808');
    expect(data['clientId'], '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31');
    expect(jsonDecode(data['config']! as String), _counted(xrayDocument()));
  });

  test('an imported XRay config is wrapped on the way to the tunnel', () {
    final server = decodeServer(id: 'a', json: xrayImportedServerJson());

    final data =
        _config(buildTunnelConfig(server))['xray_config_data']!
            as Map<String, Object?>;

    expect(jsonDecode(data['config']! as String), _counted(xrayDocument()));
    expect(data['local_port'], '10808');
  });

  test('a config stored under the old spelling of the port is still read', () {
    // Some saved configs say `localPort`, the wire form is `local_port`.
    final json = xrayIssuedServerJson();
    final container =
        (json['containers']! as List).first as Map<String, Object?>;
    final xray = container['xray']! as Map<String, Object?>;
    xray['last_config'] = (xray['last_config']! as String).replaceFirst(
      'local_port',
      'localPort',
    );

    final data =
        _config(
              buildTunnelConfig(decodeServer(id: 'a', json: json)),
            )['xray_config_data']!
            as Map<String, Object?>;

    expect(data['local_port'], '10808');
  });

  test('XRay carries no mtu, the way the original leaves it', () {
    final data =
        _config(
              buildTunnelConfig(
                decodeServer(id: 'a', json: xrayIssuedServerJson()),
              ),
            )['xray_config_data']!
            as Map<String, Object?>;

    expect(data.containsKey('mtu'), isFalse);
  });

  group('a way in with its handshake cut', () {
    Map<String, Object?> firstOutbound({
      required bool cutHandshake,
      required bool onDesktop,
    }) {
      final data =
          _config(
                buildTunnelConfig(
                  decodeServer(id: 'a', json: xrayIssuedServerJson()),
                  cutHandshake: cutHandshake,
                  onDesktop: onDesktop,
                ),
              )['xray_config_data']!
              as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;
      return (document['outbounds']! as List).first as Map<String, Object?>;
    }

    Map<String, Object?> streamOf(Map<String, Object?> outbound) =>
        outbound['streamSettings']! as Map<String, Object?>;

    test('on Android gives the app engine its set for the server', () {
      final cut = firstOutbound(cutHandshake: true, onDesktop: false);
      final plain = firstOutbound(cutHandshake: false, onDesktop: false);

      expect(cut[xrayDpiField], encodeDpiStrategy(serverHandshakeCut));
      expect(streamOf(cut).containsKey('finalmask'), isFalse);
      expect(plain.containsKey(xrayDpiField), isFalse);
    });

    test('on desktop carries the mask to the server', () {
      final cut = firstOutbound(cutHandshake: true, onDesktop: true);
      final plain = firstOutbound(cutHandshake: false, onDesktop: true);

      expect(streamOf(cut)['finalmask'], isNotNull);
      expect(streamOf(plain).containsKey('finalmask'), isFalse);
    });
  });

  group('the MASQUE entrance of an XRay access', () {
    const masque = <String, Object?>{
      'outbounds': [
        {
          'protocol': 'masque',
          'settings': {'address': '203.0.113.20', 'port': 443},
        },
      ],
    };

    Server issued({bool first = false}) {
      final json = xrayIssuedServerJson();
      final xray =
          ((json['containers']! as List).single as Map)['xray']
              as Map<String, Object?>;
      final client =
          jsonDecode(xray['last_config']! as String) as Map<String, Object?>;
      xray['last_config'] = jsonEncode({
        ...client,
        'masque_config': jsonEncode(masque),
        if (first) 'first_entrance': 'masque',
      });
      return decodeServer(id: 'a', json: json);
    }

    String firstProtocolOf(Result<Map<String, Object?>> built) {
      final data = _config(built)['xray_config_data']! as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;
      return ((document['outbounds']! as List).first as Map)['protocol']
          as String;
    }

    test('is dialled when asked for, and the main one otherwise', () {
      expect(
        firstProtocolOf(
          buildTunnelConfig(issued(), entrance: XrayEntrance.masque),
        ),
        'masque',
      );
      expect(firstProtocolOf(buildTunnelConfig(issued())), 'vless');
    });

    test('is dialled by default where this device chose it first', () {
      expect(firstProtocolOf(buildTunnelConfig(issued(first: true))), 'masque');
      expect(
        firstProtocolOf(
          buildTunnelConfig(issued(first: true), entrance: XrayEntrance.main),
        ),
        'vless',
      );
    });

    test('is missing where the access has none', () {
      final built = buildTunnelConfig(
        decodeServer(id: 'a', json: xrayIssuedServerJson()),
        entrance: XrayEntrance.masque,
      );

      expect(built, isA<Failure<Map<String, Object?>>>());
    });
  });

  test('the bypass strategy reaches the XRay document', () {
    final data =
        _config(
              buildTunnelConfig(
                decodeServer(id: 'a', json: xrayIssuedServerJson()),
                policy: TrafficPolicy(
                  rulesEnabled: true,
                  rules: [
                    TrafficRule(
                      kind: RuleKind.domain,
                      value: 'rutracker.org',
                      direction: RuleDirection.bypassDpi,
                    ),
                  ],
                ),
                dpiStrategy: const DpiStrategy(tls: DpiStream(split: ['1'])),
              ),
            )['xray_config_data']!
            as Map<String, Object?>;
    final document =
        jsonDecode(data['config']! as String) as Map<String, Object?>;

    expect([
      for (final outbound in document['outbounds']! as List)
        (outbound as Map<String, Object?>)['tag'],
    ], contains('direct-dpi'));
  });

  test('an including list of programs keeps the chosen wholly inside the '
      'XRay core', () {
    List<Object?> tagsOf({required bool appEngineReady}) {
      final data =
          _config(
                buildTunnelConfig(
                  decodeServer(id: 'a', json: xrayIssuedServerJson()),
                  policy: TrafficPolicy(
                    rulesEnabled: true,
                    defaultDirection: RuleDirection.bypass,
                    appsEnabled: true,
                    appsMode: AppsMode.onlyListed,
                    appPaths: [r'C:\Program Files\Bank\bank.exe'],
                    rules: [
                      TrafficRule(
                        kind: RuleKind.domain,
                        value: 'example.org',
                        direction: RuleDirection.tunnel,
                      ),
                    ],
                  ),
                  onDesktop: true,
                  appEngineReady: appEngineReady,
                ),
              )['xray_config_data']!
              as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;
      final routing = document['routing']! as Map<String, Object?>;
      return [
        for (final rule in routing['rules']! as List)
          (rule as Map<String, Object?>)['ruleTag'],
      ];
    }

    bool sendsTheRestPast(List<Object?> tags) =>
        tags.any((tag) => '$tag'.contains(':${XrayRuleTag.byDefault}:'));

    expect(sendsTheRestPast(tagsOf(appEngineReady: true)), isFalse);
    expect(
      sendsTheRestPast(tagsOf(appEngineReady: false)),
      isTrue,
      reason: 'without the driver the list is not in force',
    );
  });

  group('on Windows with winws2 beside the session', () {
    final policy = TrafficPolicy(
      rulesEnabled: true,
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'rutracker.org',
          direction: RuleDirection.bypassDpi,
        ),
      ],
    );
    const strategy = DpiStrategy(tls: DpiStream(split: ['1']));

    Map<String, Object?> configOf(
      Map<String, Object?> serverJson, {
      required bool engineReady,
      TrafficPolicy? rules,
    }) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: serverJson),
        policy: rules ?? policy,
        onDesktop: true,
        routesNames: true,
        dpiStrategy: strategy,
        services: dpiServiceStrategies(const [
          DpiService.youtube,
        ], streamFakeAccepted: true),
        dpiEngineReady: engineReady,
      ),
    );

    test('the session carries the plan for it', () {
      final config = configOf(amneziaServerJson(), engineReady: true);

      final plan = config[DpiEngineKeys.plan]! as Map<String, Object?>;
      final profiles = plan[DpiEngineKeys.profiles]! as List<Object?>;
      expect((profiles.first! as Map<String, Object?>)[DpiEngineKeys.names], [
        'rutracker.org',
      ]);
    });

    test('a service is routed past the tunnel like any other name', () {
      final config = configOf(amneziaServerJson(), engineReady: true);

      final rules = config[SplitTunnelKeys.domainRules]! as List<Object?>;
      expect(
        rules,
        contains(
          equals(<String, Object?>{
            'kind': 'zone',
            'value': 'youtube.com',
            'direction': 'bypass',
          }),
        ),
      );
    });

    test('a rule of its own keeps a service name from the routes and the plan '
        'alike, and only in force', () {
      final written = TrafficPolicy(
        rulesEnabled: true,
        groups: const [RuleGroup(id: 'g', name: 'Video')],
        rules: const [
          TrafficRule(
            kind: RuleKind.zone,
            value: 'youtube.com',
            direction: RuleDirection.tunnel,
            groupId: 'g',
          ),
        ],
      );

      for (final (rules, leftToService) in [
        (written, false),
        (
          written.copyWith(
            rules: [written.rules.single.copyWith(enabled: false)],
          ),
          true,
        ),
        (
          written.copyWith(
            groups: [written.groups.single.copyWith(enabled: false)],
          ),
          true,
        ),
        (written.copyWith(rulesEnabled: false), true),
      ]) {
        final config = configOf(
          amneziaServerJson(),
          engineReady: true,
          rules: rules,
        );

        final plan = config[DpiEngineKeys.plan]! as Map<String, Object?>;
        final treated = [
          for (final profile in plan[DpiEngineKeys.profiles]! as List<Object?>)
            ...(profile! as Map<String, Object?>)[DpiEngineKeys.names]!
                as List<Object?>,
        ];
        final routed = [
          for (final rule
              in config[SplitTunnelKeys.domainRules]! as List<Object?>)
            if (rule case {'value': 'youtube.com', 'direction': 'bypass'}) rule,
        ];
        expect(treated.contains('youtube.com'), leftToService);
        expect(routed, hasLength(leftToService ? 1 : 0));
      }
    });

    test('the XRay core leaves the handshakes to winws2', () {
      final data =
          configOf(
                xrayIssuedServerJson(),
                engineReady: true,
              )['xray_config_data']!
              as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;

      expect([
        for (final outbound in document['outbounds']! as List)
          (outbound as Map<String, Object?>)['tag'],
      ], isNot(contains('direct-dpi')));
    });

    test('without the component nothing changes', () {
      final config = configOf(amneziaServerJson(), engineReady: false);

      expect(config.containsKey(DpiEngineKeys.plan), isFalse);
      final rules = config[SplitTunnelKeys.domainRules]! as List<Object?>;
      expect(
        rules.any(
          (rule) => (rule! as Map<String, Object?>)['value'] == 'youtube.com',
        ),
        isFalse,
      );
    });
  });

  /// The desktop service compares the two to take a server of the other engine
  /// without a reconnect, and reads the same file in its tests.
  test('one policy is written for either engine as the service compares', () {
    Map<String, Object?> written(
      Map<String, Object?> server,
      TrafficPolicy policy, {
      bool bypassLocalNetwork = false,
      Ipv6Mode ipv6 = Ipv6Mode.block,
    }) {
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: server),
          policy: policy,
          onDesktop: true,
          routesNames: true,
          bypassLocalNetwork: bypassLocalNetwork,
          ipv6: ipv6,
        ),
      );
      final data = config['awg_config_data'] as Map<String, Object?>?;
      return {
        ...config,
        if (data != null)
          'awg_config_data': {
            'allowed_ips': data['allowed_ips'],
            'client_ip': data['client_ip'],
          },
      }..removeWhere(
        (key, _) => key == 'xray_config_data' || key == 'sessionConfigDigest',
      );
    }

    final pairs = [
      for (final (about, policy, rules, lan, ipv6) in [
        ('no rules', 'plain', false, false, Ipv6Mode.block),
        ('rules on with none written', 'plain', true, false, Ipv6Mode.block),
        ('the local network past', 'local', false, true, Ipv6Mode.block),
        ('IPv6 past', 'ipv6', false, false, Ipv6Mode.bypass),
      ])
        {
          'about': about,
          'policy': policy,
          for (final (engine, server) in [
            ('wireGuard', amneziaServerJson()),
            ('xray', xrayIssuedServerJson()),
          ])
            engine: written(
              server,
              TrafficPolicy(rulesEnabled: rules),
              bypassLocalNetwork: lan,
              ipv6: ipv6,
            ),
        },
    ];

    final shared = File('test/data/tunnel/family_pairs.json');
    expect(jsonDecode(shared.readAsStringSync()), {'pairs': pairs});
  });

  test('a protocol the tunnel cannot raise is refused by name', () {
    final server = decodeServer(id: 'a', json: openVpnServerJson());

    expect(
      buildTunnelConfig(server),
      isA<Failure<Map<String, Object?>>>().having(
        (result) => result.failure,
        'failure',
        const ConfigFailure(ConfigFailureReason.unsupportedProtocol),
      ),
    );
  });

  test('a container without a client half has nothing to connect with', () {
    final json = amneziaServerJson();
    final container =
        (json['containers']! as List).first as Map<String, Object?>;
    (container['awg']! as Map<String, Object?>).remove('last_config');

    expect(
      buildTunnelConfig(decodeServer(id: 'a', json: json)),
      isA<Failure<Map<String, Object?>>>().having(
        (result) => result.failure,
        'failure',
        const ConfigFailure(ConfigFailureReason.missing),
      ),
    );
  });

  test('the mtu from the settings replaces the one in the config', () {
    final server = decodeServer(id: 'a', json: amneziaServerJson());

    final overridden = _config(buildTunnelConfig(server, mtu: 1280));
    final data = overridden['awg_config_data']! as Map<String, Object?>;
    expect(data['mtu'], '1280');

    final untouched = _config(buildTunnelConfig(server));
    final original =
        (untouched['awg_config_data']! as Map<String, Object?>)['mtu'];
    expect(original, isNot('1280'));
  });

  test('the service is told whether a network change reconnects', () {
    final server = decodeServer(id: 'a', json: amneziaServerJson());

    expect(
      _config(buildTunnelConfig(server))['reconnectOnNetworkChange'],
      isTrue,
    );
    expect(
      _config(
        buildTunnelConfig(server, reconnectOnNetworkChange: false),
      )['reconnectOnNetworkChange'],
      isFalse,
    );
  });

  test('the service is told to wait for a network only when asked', () {
    final server = decodeServer(id: 'a', json: amneziaServerJson());

    expect(
      _config(buildTunnelConfig(server)),
      isNot(contains('waitForNetwork')),
    );
    expect(
      _config(
        buildTunnelConfig(server, waitForNetwork: true),
      )['waitForNetwork'],
      isTrue,
    );
  });

  group('the rules a config was issued under', () {
    Server underCondition(KeyBoundRules rules) {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.copyWith(keyBoundRules: rules),
      );
    }

    const KeyBoundRules zoneOut = KeyBoundRules(
      issuedBy: 'Office',
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
      ],
    );

    Map<String, Object?> raised(
      Server server, {
      TrafficPolicy policy = TrafficPolicy.empty,
      bool onDesktop = true,
    }) => _config(
      buildTunnelConfig(
        server,
        policy: policy,
        routesNames: true,
        onDesktop: onDesktop,
      ),
    );

    test('reach the side that acts on names', () {
      final config = raised(underCondition(zoneOut));

      expect(config['domainRules'], [
        {'kind': 'zone', 'value': 'ru', 'direction': 'bypass'},
      ]);
    });

    test('act while the rules of the device are switched off', () {
      final config = raised(underCondition(zoneOut));

      expect(config['splitTunnelDefault'], 'tunnel');
      expect(config['domainRules'], isNotEmpty);
    });

    test('win over a rule of the device about the same thing', () {
      final config = raised(
        underCondition(zoneOut),
        policy: TrafficPolicy(
          rulesEnabled: true,
          rules: [
            TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.tunnel,
            ),
          ],
        ),
      );

      expect(config['domainRules'], [
        {'kind': 'zone', 'value': 'ru', 'direction': 'bypass'},
      ]);
    });

    test('the applications of the key reach the tunnel in their own mode', () {
      final config = raised(
        underCondition(
          const KeyBoundRules(
            apps: ['com.example.bank'],
            appsMode: AppsMode.onlyListed,
          ),
        ),
        onDesktop: false,
      );

      expect(config['appSplitTunnelType'], 1);
      expect(config['splitTunnelApps'], ['com.example.bank']);
    });

    test('the applications of the key say nothing to the desktop', () {
      final config = raised(
        underCondition(const KeyBoundRules(apps: ['com.example.bank'])),
      );

      expect(config['appSplitTunnelType'], 0);
      expect(config['splitTunnelApps'], isEmpty);
    });

    test('the container being raised is the one whose rules travel', () {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      final second = ContainerConfig(
        containerName: 'verqis-awg-alt',
        protocolConfig: server.containers.single.protocolConfig,
      );
      final both = server
          .withContainer(
            server.containers.single.copyWith(keyBoundRules: zoneOut),
          )
          .copyWith(
            containers: [
              server.containers.single.copyWith(keyBoundRules: zoneOut),
              second,
            ],
          );

      final fallback = _config(
        buildTunnelConfig(
          both,
          containerName: 'verqis-awg-alt',
          routesNames: true,
          onDesktop: true,
        ),
      );

      expect(fallback.containsKey('domainRules'), isFalse);
    });

    test('a config without a condition is built exactly as before', () {
      final plain = decodeServer(id: 'a', json: amneziaServerJson());

      expect(raised(plain).containsKey('domainRules'), isFalse);
      expect(raised(plain)['splitTunnelType'], 0);
    });
  });

  group('rules held to a protocol and ports', () {
    final quic = FlowCondition.of(
      network: RuleNetwork.udp,
      ports: parseRulePorts('443').ranges,
    );
    final policy = TrafficPolicy(
      rulesEnabled: true,
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'youtube.com',
          direction: RuleDirection.block,
          flow: quic,
        ),
        TrafficRule(
          kind: RuleKind.zone,
          value: 'example.ru',
          direction: RuleDirection.bypass,
          flow: quic,
        ),
      ],
    );

    Map<String, Object?> raised({required bool onDesktop}) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: amneziaServerJson()),
        policy: policy,
        routesNames: true,
        onDesktop: onDesktop,
      ),
    );

    test('reach the Android classifier whole, condition and all', () {
      expect(raised(onDesktop: false)['domainRules'], [
        {
          'kind': 'zone',
          'value': 'youtube.com',
          'direction': 'block',
          'network': 'udp',
          'ports': '443',
        },
        {
          'kind': 'zone',
          'value': 'example.ru',
          'direction': 'bypass',
          'network': 'udp',
          'ports': '443',
        },
      ]);
    });

    test('reach the desktop service only as a refusal, the rest is left out '
        'rather than widened to every flow', () {
      expect(raised(onDesktop: true)['domainRules'], [
        {
          'kind': 'zone',
          'value': 'youtube.com',
          'direction': 'block',
          'network': 'udp',
          'ports': '443',
        },
      ]);
    });
  });

  group('a list fetched into a file', () {
    final written = writeRuleList(names: ['cdn.example'], zones: ['example']);
    final group = RuleGroup.named(
      'Public',
      source: RuleSource(
        url: 'https://example.org/list.txt',
        direction: RuleDirection.bypass,
        lists: [written.description],
      ),
    );
    TrafficPolicy listing({String? table, bool described = true}) =>
        TrafficPolicy(
          rulesEnabled: true,
          groups: [
            described
                ? group
                : group.copyWith(
                    source: group.source?.copyWith(lists: const []),
                  ),
          ],
          rules: [
            TrafficRule(
              kind: RuleKind.list,
              value: written.description.digest,
              direction: RuleDirection.bypass,
              groupId: group.id,
              table: table,
            ),
          ],
        );

    test('reaches the core by its table', () {
      expect(
        buildTunnelConfig(
          decodeServer(id: 'a', json: xrayIssuedServerJson()),
          policy: listing(table: written.tableDigest),
        ),
        isA<Success<Map<String, Object?>>>(),
      );
    });

    for (final (name, policy) in [
      ('without its table', listing()),
      (
        'without its file recorded',
        listing(table: written.tableDigest, described: false),
      ),
    ]) {
      test('$name refuses the session rather than send it the default way', () {
        expect(
          (buildTunnelConfig(
            decodeServer(id: 'a', json: xrayIssuedServerJson()),
            policy: policy,
          ) as Failure<Map<String, Object?>>).failure,
          const ConfigFailure(ConfigFailureReason.ruleListMissing),
        );
      });
    }

    Map<String, Object?> raised({required bool keepsRuleLists}) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: amneziaServerJson()),
        policy: listing(table: written.tableDigest),
        onDesktop: true,
        routesNames: true,
        keepsRuleLists: keepsRuleLists,
      ),
    );

    test('reaches the desktop service by its file', () {
      final config = raised(keepsRuleLists: true);

      expect(ruleListsInConfig(jsonEncode(config)), {
        written.description.digest,
      });
    });

    test('is left out for a service that keeps no lists', () {
      final config = raised(keepsRuleLists: false);

      expect(ruleListsInConfig(jsonEncode(config)), isEmpty);
    });
  });

  group('the networks the tunnel is not wanted in', () {
    final server = decodeServer(id: 'a', json: amneziaServerJson());

    test('travel as fingerprints, with no caption among them', () {
      final config = _config(
        buildTunnelConfig(
          server,
          trustedNetworks: const [
            TrustedNetwork(
              fingerprint: NetworkFingerprint(
                transport: NetworkTransport.wifi,
                subnet: '192.168.1.0/24',
                gateway: '192.168.1.1',
              ),
              label: 'Home',
              name: 'FRITZ!Box',
            ),
            TrustedNetwork(
              fingerprint: NetworkFingerprint(
                transport: NetworkTransport.cellular,
              ),
            ),
          ],
        ),
      );

      expect(config['trustedNetworks'], [
        {
          'transport': 'wifi',
          'subnet': '192.168.1.0/24',
          'gateway': '192.168.1.1',
        },
        {'transport': 'cellular'},
      ]);
    });

    /// The service reads an absent key as «no rule at all».
    test('leave the key out entirely when there are none', () {
      expect(
        _config(buildTunnelConfig(server)).containsKey('trustedNetworks'),
        isFalse,
      );
    });
  });

  test('a server without containers has nothing to connect with', () {
    final server = decodeServer(id: 'a', json: const {'description': 'Empty'});

    expect(buildTunnelConfig(server), isA<Failure<Map<String, Object?>>>());
  });
  test('a container of the withdrawn olcRTC raises nothing', () {
    final server = decodeServer(
      id: 'a',
      json: <String, Object?>{
        'hostName': 'telemost.yandex.ru',
        'defaultContainer': 'amnezia-olcrtc',
        'containers': <Object?>[
          <String, Object?>{
            'container': 'amnezia-olcrtc',
            'olcrtc': <String, Object?>{
              'last_config': jsonEncode(<String, Object?>{
                'provider': 'telemost',
                'room': 'https://telemost.yandex.ru/j/123',
              }),
            },
          },
        ],
      },
    );

    expect(buildTunnelConfig(server), isA<Failure<Map<String, Object?>>>());
  });

  /// The receive position for the second link is taken as the session is raised.
  group('the second channel', () {
    test('is named in every config', () {
      final config = _config(
        buildTunnelConfig(decodeServer(id: 'a', json: amneziaServerJson())),
      );

      expect(config[ConfigKeys.dualPath], 'off');
    });

    test('carries the mode it was built with', () {
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: amneziaServerJson()),
          dualPath: DualPathMode.handover,
        ),
      );

      expect(config[ConfigKeys.dualPath], 'handover');
    });
  });

  group('a container whose server sends services out through WARP', () {
    Object? plainNamesOf(Server server, {bool patched = true}) {
      final container = server.containers.single;
      final chosen = server.withContainer(
        patched
            ? container.withPatch(
                ServerPatchId.warpExit,
                WarpExitPatch.encodeServices({CheckedService.claude}),
              )
            : container,
      );
      return _config(buildTunnelConfig(chosen))[ConfigKeys.plainDnsNames];
    }

    test('a tunnel container asks their names in plain DNS', () {
      expect(
        plainNamesOf(decodeServer(id: 'a', json: amneziaServerJson())),
        warpServiceDomains[CheckedService.claude],
      );
    });

    test('a container without the exit names none', () {
      expect(
        plainNamesOf(
          decodeServer(id: 'a', json: amneziaServerJson()),
          patched: false,
        ),
        isNull,
      );
    });

    test('XRay carries the name to the server itself', () {
      expect(
        plainNamesOf(decodeServer(id: 'a', json: xrayIssuedServerJson())),
        isNull,
      );
    });
  });

  group('a selector of the session', () {
    final policy = TrafficPolicy(
      rulesEnabled: true,
      selectors: const [TrafficSelector(id: 'v', name: 'V')],
      rules: [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'video.example',
          direction: RuleDirection.tunnel,
          selectorId: 'v',
        ),
      ],
    );

    Map<String, Object?> documentOf(
      Server server,
      SelectorPick pick, {
      List<Server> servers = const [],
      DateTime? now,
    }) {
      final data =
          _config(
                buildTunnelConfig(
                  server,
                  servers: servers,
                  policy: policy,
                  selectorPicks: {'v': pick},
                  now: now,
                ),
              )['xray_config_data']!
              as Map<String, Object?>;
      return jsonDecode(data['config']! as String) as Map<String, Object?>;
    }

    Map<String, Object?>? selectorOutbound(Map<String, Object?> document) =>
        readObjectList(
          document,
          'outbounds',
        ).where((outbound) => outbound['tag'] == 'sel-v').firstOrNull;

    test('leads to another XRay server through its outbound', () {
      final other = decodeServer(id: 'b', json: xrayIssuedServerJson());
      final session = decodeServer(id: 'a', json: xrayIssuedServerJson());

      final document = documentOf(
        session,
        const SelectorPickServer('b'),
        servers: [session, other],
      );

      expect(selectorOutbound(document)?['protocol'], 'vless');
    });

    test('says beside the document which outbounds are the tunnel', () {
      final other = decodeServer(id: 'b', json: xrayIssuedServerJson());
      final session = decodeServer(id: 'a', json: xrayIssuedServerJson());

      final data =
          _config(
                buildTunnelConfig(
                  session,
                  servers: [session, other],
                  policy: policy,
                  selectorPicks: const {'v': SelectorPickServer('b')},
                ),
              )['xray_config_data']!
              as Map<String, Object?>;

      expect(data['tunnelOutbounds'], ['proxy']);
    });

    test('a mark on one server does not resolve for the other', () {
      final now = DateTime.utc(2026, 12, 17);
      final marked = now.add(const Duration(hours: 1));
      List<Object?> resolving({DateTime? session, DateTime? other}) {
        final servers = [
          decodeServer(
            id: 'a',
            json: xrayIssuedServerJson(),
          ).copyWith(namesOnDeviceUntil: session),
          decodeServer(
            id: 'b',
            json: xrayIssuedServerJson(),
          ).copyWith(namesOnDeviceUntil: other),
        ];
        final document = documentOf(
          servers.first,
          const SelectorPickServer('b'),
          servers: servers,
          now: now,
        );
        return [
          for (final outbound in readObjectList(document, 'outbounds'))
            if (outbound.containsKey('targetStrategy')) outbound['tag'],
        ];
      }

      expect(resolving(session: marked), ['proxy']);
      expect(resolving(other: marked), ['sel-v']);
      expect(resolving(other: now), isEmpty);
    });

    test('a server that is not XRay leaves the rule in the tunnel', () {
      final session = decodeServer(id: 'a', json: xrayIssuedServerJson());
      final other = decodeServer(id: 'b', json: amneziaServerJson());

      final document = documentOf(
        session,
        const SelectorPickServer('b'),
        servers: [session, other],
      );

      expect(selectorOutbound(document), isNull);
    });

    test('direct needs no server at all', () {
      final session = decodeServer(id: 'a', json: xrayIssuedServerJson());

      expect(
        selectorOutbound(
          documentOf(session, const SelectorPickDirect()),
        )?['protocol'],
        'freedom',
      );
    });
  });

  group('an XRay container whose server runs Tor', () {
    Server withTor({MultihopExit? chain}) {
      final server = decodeServer(id: 'a', json: xrayIssuedServerJson());
      return server.withContainer(
        server.containers.single.copyWith(
          patches: const {ServerPatchId.torOnion: {}},
          multihopExit: chain,
        ),
      );
    }

    String documentOf(Server server, {List<Server> servers = const []}) {
      final data =
          _config(
                buildTunnelConfig(server, servers: servers),
              )['xray_config_data']!
              as Map<String, Object?>;
      return data['config']! as String;
    }

    test('fakes .onion, so the server gets the name', () {
      expect(documentOf(withTor()), contains('domain:onion'));
    });

    test('a server without it is left alone', () {
      expect(
        documentOf(decodeServer(id: 'a', json: xrayIssuedServerJson())),
        isNot(contains('domain:onion')),
      );
    });

    test('through a chain the name would leave at the exit, so no', () {
      final exitJson = xrayIssuedServerJson()..['hostName'] = '198.51.100.7';
      final exit = decodeServer(id: 'b', json: exitJson);
      final entry = withTor(
        chain: const MultihopExit(serverId: 'b', container: 'amnezia-xray'),
      );

      expect(
        documentOf(entry, servers: [entry, exit]),
        isNot(contains('domain:onion')),
      );
    });
  });

  group('a container that is the entry of a chain', () {
    Server entry() {
      final server = decodeServer(id: 'a', json: xrayIssuedServerJson());
      return server.withContainer(
        server.containers.single.copyWith(
          multihopExit: const MultihopExit(
            serverId: 'b',
            container: 'amnezia-xray',
          ),
        ),
      );
    }

    Server exit() {
      final json = xrayIssuedServerJson()
        ..['hostName'] = '198.51.100.7'
        ..['description'] = 'Exit';
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['xray']! as Map<String, Object?>)['last_config'] = jsonEncode({
        'config': jsonEncode(xrayDocument(host: '198.51.100.7')),
        'local_port': '10809',
        'clientId': 'exit-client',
      });
      return decodeServer(id: 'b', json: json);
    }

    String addressOf(Map<String, Object?> outbound) =>
        (outbound['settings']! as Map<String, Object?>)['address']! as String;

    List<Map<String, Object?>> outboundsOf(Server server, List<Server> all) {
      final data =
          _config(buildTunnelConfig(server, servers: all))['xray_config_data']!
              as Map<String, Object?>;
      final document = jsonDecode(data['config']! as String);
      return [
        for (final outbound
            in (document as Map<String, Object?>)['outbounds']! as List)
          outbound as Map<String, Object?>,
      ];
    }

    test('the exit dials first and the entry carries it', () {
      final outbounds = outboundsOf(entry(), [entry(), exit()]);

      expect(
        [for (final outbound in outbounds) outbound['tag']],
        ['proxy', 'entry', 'direct', 'block'],
      );
      expect(
        outbounds.first['streamSettings'],
        containsPair('sockopt', containsPair('dialerProxy', 'entry')),
      );
      expect(addressOf(outbounds.first), '198.51.100.7');
      expect(addressOf(outbounds[1]), '203.0.113.20');
    });

    test('the port the tunnel talks to is the one of the entry', () {
      final data =
          _config(
                buildTunnelConfig(entry(), servers: [entry(), exit()]),
              )['xray_config_data']!
              as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;

      expect(data['local_port'], '10808');
      expect(
        ((document['inbounds']! as List).single
            as Map<String, Object?>)['port'],
        10808,
      );
    });

    test('the config still names the entry as the host', () {
      final config = _config(
        buildTunnelConfig(entry(), servers: [entry(), exit()]),
      );

      expect(config['hostName'], '203.0.113.20');
    });

    test('an exit that is gone refuses the connection', () {
      expect(
        buildTunnelConfig(entry(), servers: [entry()]),
        isA<Failure<Map<String, Object?>>>().having(
          (result) => result.failure,
          'failure',
          const ConfigFailure(ConfigFailureReason.chainExitMissing),
        ),
      );
    });

    test('an exit that picks among servers refuses the connection', () {
      final json = xrayIssuedServerJson()..['description'] = 'Exit';
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['xray']! as Map<String, Object?>)['last_config'] = jsonEncode({
        'config': jsonEncode({
          ...xrayDocument(host: '198.51.100.7'),
          'routing': {
            'balancers': [
              {
                'tag': 'auto',
                'selector': ['proxy'],
              },
            ],
          },
        }),
        'local_port': '10809',
        'clientId': 'exit-client',
      });
      final balanced = decodeServer(id: 'b', json: json);

      expect(
        buildTunnelConfig(entry(), servers: [entry(), balanced]),
        isA<Failure<Map<String, Object?>>>().having(
          (result) => result.failure,
          'failure',
          const ConfigFailure(ConfigFailureReason.chainBalanced),
        ),
      );
    });

    test('a balancer with no pick yet stays in the tunnel', () {
      final json = xrayIssuedServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      final servers = xrayDocument(host: '198.51.100.7')['outbounds']! as List;
      (container['xray']! as Map<String, Object?>)['last_config'] = jsonEncode({
        'config': jsonEncode({
          ...xrayDocument(host: '198.51.100.7'),
          'outbounds': [
            {'protocol': 'freedom', 'tag': 'direct'},
            {...servers.first as Map<String, Object?>, 'tag': 'proxy'},
          ],
          'routing': {
            'balancers': [
              {
                'tag': 'auto',
                'selector': ['proxy'],
                'fallbackTag': 'direct',
                'strategy': {'type': 'leastPing'},
              },
            ],
            'rules': [
              {'network': 'tcp,udp', 'balancerTag': 'auto'},
            ],
          },
        }),
        'local_port': '10809',
        'clientId': 'client',
      });
      final server = decodeServer(id: 'a', json: json);
      final data =
          _config(
                buildTunnelConfig(server, servers: [server]),
              )['xray_config_data']!
              as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;
      final balancers =
          (document['routing']! as Map<String, Object?>)['balancers']! as List;

      expect(((document['outbounds']! as List).first as Map)['tag'], 'proxy');
      expect((balancers.single as Map)['fallbackTag'], 'proxy');
      expect(data[ConfigKeys.tunnelOutbounds], ['proxy']);
    });

    test('an exit that no longer runs XRay refuses it too', () {
      final wireGuard = decodeServer(
        id: 'b',
        json: amneziaServerJson()..['description'] = 'Exit',
      );

      expect(
        buildTunnelConfig(entry(), servers: [entry(), wireGuard]),
        isA<Failure<Map<String, Object?>>>().having(
          (result) => result.failure,
          'failure',
          const ConfigFailure(ConfigFailureReason.chainExitMissing),
        ),
      );
    });

    test('a cut handshake is the entry\'s', () {
      final data =
          _config(
                buildTunnelConfig(
                  entry(),
                  servers: [entry(), exit()],
                  cutHandshake: true,
                ),
              )['xray_config_data']!
              as Map<String, Object?>;
      final outbounds =
          (jsonDecode(data['config']! as String)
                  as Map<String, Object?>)['outbounds']!
              as List;

      bool cut(Object? outbound) =>
          (outbound as Map<String, Object?>).containsKey(xrayDpiField);
      expect(cut(outbounds[0]), isFalse);
      expect(cut(outbounds[1]), isTrue);
    });

    test('a container without a chain is built the way it was', () {
      final plain = decodeServer(id: 'a', json: xrayIssuedServerJson());
      final data =
          _config(
                buildTunnelConfig(plain, servers: [plain, exit()]),
              )['xray_config_data']!
              as Map<String, Object?>;

      expect(jsonDecode(data['config']! as String), _counted(xrayDocument()));
    });
  });

  group('a chain the client builds', () {
    Server going(Server server, List<ClientEntry> hops) =>
        server.withContainer(server.containers.single.goingThrough(hops));

    Server awg(String id, String host, {ClientEntry? through}) => going(
      decodeServer(
        id: id,
        json: amneziaServerJson(host: host),
      ),
      [?through],
    );

    Server xray(String id, String host, {ClientEntry? through}) {
      final json = xrayIssuedServerJson()..['hostName'] = host;
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['xray']! as Map<String, Object?>)['last_config'] = jsonEncode({
        'config': jsonEncode(xrayDocument(host: host)),
        'local_port': '10808',
        'clientId': '$id-client',
      });
      return going(decodeServer(id: id, json: json), [?through]);
    }

    ClientEntry at(Server server) => ClientEntry(
      serverId: server.id,
      container: server.containers.single.containerName,
    );

    Map<String, Object?> nested(Map<String, Object?> config) =>
        config[ConfigKeys.clientEntry]! as Map<String, Object?>;

    const throughAwg = ClientEntry(serverId: 'e', container: 'amnezia-awg');
    const throughXray = ClientEntry(serverId: 'e', container: 'amnezia-xray');

    Matcher refused(ConfigFailureReason reason) =>
        isA<Failure<Map<String, Object?>>>().having(
          (result) => result.failure,
          'failure',
          ConfigFailure(reason),
        );

    test('the WireGuard family carries the entry beside the exit', () {
      final exit = awg('x', '198.51.100.7', through: throughAwg);
      final entry = awg('e', '203.0.113.20');

      final config = _config(buildTunnelConfig(exit, servers: [exit, entry]));
      final first = config[ConfigKeys.clientEntry]! as Map<String, Object?>;
      final data = first['awg_config_data']! as Map<String, Object?>;

      expect(first['protocol'], 'awg');
      expect(first['hostName'], '203.0.113.20');
      expect(data['hostName'], '203.0.113.20');
      expect(config['hostName'], '198.51.100.7');
    });

    test('XRay puts the exit first in the document of the entry', () {
      final exit = xray('x', '198.51.100.7', through: throughXray);
      final entry = xray('e', '203.0.113.20');

      final data =
          _config(
                buildTunnelConfig(exit, servers: [exit, entry]),
              )['xray_config_data']!
              as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;
      final outbounds = [
        for (final outbound in document['outbounds']! as List)
          outbound as Map<String, Object?>,
      ];

      expect(outbounds.first['tag'], 'proxy');
      expect(
        outbounds.first['streamSettings'],
        containsPair('sockopt', containsPair('dialerProxy', 'entry')),
      );
      expect(outbounds[1]['tag'], 'entry');
    });

    test('an entry that is gone refuses the connection', () {
      final exit = awg('x', '198.51.100.7', through: throughAwg);

      expect(
        buildTunnelConfig(exit, servers: [exit]),
        refused(ConfigFailureReason.chainEntryMissing),
      );
    });

    List<Map<String, Object?>> outboundsOf(Map<String, Object?> config) {
      final data = config['xray_config_data']! as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;
      return [
        for (final outbound in document['outbounds']! as List)
          outbound as Map<String, Object?>,
      ];
    }

    test('AmneziaWG goes through the door of an XRay entry', () {
      final exit = awg('x', '198.51.100.7', through: throughXray);
      final entry = xray('e', '203.0.113.20');

      final config = _config(buildTunnelConfig(exit, servers: [exit, entry]));
      final first = config[ConfigKeys.clientEntry]! as Map<String, Object?>;
      final door = first['door']! as Map<String, Object?>;
      final data = first['xray_config_data']! as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;
      final inbound =
          (document['inbounds']! as List).single as Map<String, Object?>;

      expect(first['protocol'], 'xray');
      expect(first['hostName'], '203.0.113.20');
      expect(door['port'], inInclusiveRange(20000, 29999));
      expect(inbound, containsPair('listen', '127.0.0.1'));
      expect(inbound, containsPair('port', door['port']));
      expect(inbound['settings'], containsPair('udp', true));
      expect(config['hostName'], '198.51.100.7');
    });

    test('XRay dials its server through the door of an AmneziaWG entry', () {
      final exit = xray('x', '198.51.100.7', through: throughAwg);
      final entry = awg('e', '203.0.113.20');

      final config = _config(buildTunnelConfig(exit, servers: [exit, entry]));
      final first = config[ConfigKeys.clientEntry]! as Map<String, Object?>;
      final door = first['door']! as Map<String, Object?>;
      final outbounds = outboundsOf(config);
      final bridge = outbounds.singleWhere(
        (outbound) => outbound['tag'] == 'chain-door',
      );
      final settings = bridge['settings']! as Map<String, Object?>;

      expect(first['protocol'], 'awg');
      expect(
        outbounds.first['streamSettings'],
        containsPair('sockopt', containsPair('dialerProxy', 'chain-door')),
      );
      expect(settings, containsPair('port', door['port']));
    });

    test('the door is the same for one pair and another for another', () {
      Map<String, Object?> doorOf(Server exit, Server entry) =>
          (_config(
                    buildTunnelConfig(exit, servers: [exit, entry]),
                  )[ConfigKeys.clientEntry]!
                  as Map<String, Object?>)['door']!
              as Map<String, Object?>;
      final exit = awg('x', '198.51.100.7', through: throughXray);

      expect(
        doorOf(exit, xray('e', '203.0.113.20')),
        doorOf(exit, xray('e', '203.0.113.20')),
      );
      expect(
        doorOf(exit, xray('e', '203.0.113.20'))['password'],
        isNot(
          doorOf(
            awg(
              'y',
              '198.51.100.8',
              through: const ClientEntry(
                serverId: 'f',
                container: 'amnezia-xray',
              ),
            ),
            xray('f', '203.0.113.21'),
          )['password'],
        ),
      );
    });

    test('a chain within one family needs no door', () {
      final exit = awg('x', '198.51.100.7', through: throughAwg);
      final entry = awg('e', '203.0.113.20');

      final config = _config(buildTunnelConfig(exit, servers: [exit, entry]));

      expect(config[ConfigKeys.clientEntry], isNot(contains('door')));
    });

    test('every server of a chain is inside the one before it', () {
      final hops = [
        awg('a', '203.0.113.21'),
        awg('b', '203.0.113.22'),
        awg('c', '203.0.113.23'),
      ];
      final exit = going(awg('x', '198.51.100.7'), [...hops.map(at)]);

      final config = _config(buildTunnelConfig(exit, servers: [exit, ...hops]));

      expect(nested(config)['hostName'], '203.0.113.23');
      expect(nested(nested(config))['hostName'], '203.0.113.22');
      final first = nested(nested(nested(config)));
      expect(first['hostName'], '203.0.113.21');
      expect(first, isNot(contains(ConfigKeys.clientEntry)));
    });

    test('XRay between two of another family has a door on each side', () {
      final hops = [
        awg('a', '203.0.113.21'),
        xray('b', '203.0.113.22'),
        xray('c', '203.0.113.23'),
      ];
      final exit = going(awg('x', '198.51.100.7'), [...hops.map(at)]);

      final config = _config(buildTunnelConfig(exit, servers: [exit, ...hops]));
      final core = nested(config);
      final lower = nested(core)['door']! as Map<String, Object?>;
      final outbounds = outboundsOf(core);

      expect(core['protocol'], 'xray');
      expect(core['hostName'], '203.0.113.22');
      expect(nested(core)['hostName'], '203.0.113.21');
      expect(lower['port'], isNot((core['door']! as Map)['port']));
      expect(
        [for (final outbound in outbounds) outbound['tag']],
        ['proxy', 'entry', 'chain-door'],
      );
      expect(
        outbounds[1]['streamSettings'],
        containsPair('sockopt', containsPair('dialerProxy', 'chain-door')),
      );
      expect(outbounds.last['settings'], containsPair('port', lower['port']));
    });

    test('an XRay exit takes the XRay servers right before it along', () {
      final hops = [
        awg('a', '203.0.113.21'),
        awg('b', '203.0.113.22'),
        xray('c', '203.0.113.23'),
      ];
      final exit = going(xray('x', '198.51.100.7'), [...hops.map(at)]);

      final config = _config(buildTunnelConfig(exit, servers: [exit, ...hops]));

      expect(
        [for (final outbound in outboundsOf(config).take(2)) outbound['tag']],
        ['proxy', 'entry'],
      );
      expect(nested(config)['hostName'], '203.0.113.22');
      expect(nested(config), contains('door'));
      expect(nested(nested(config))['hostName'], '203.0.113.21');
      expect(nested(nested(config)), isNot(contains('door')));
    });

    final kept = ChainStay(
      subnets: const ['192.0.2.0/24'],
      packedRanges: packRanges(const ['192.0.2.0/24']),
    );

    test('what leaves from a server goes to its engine packed', () {
      final hops = [awg('a', '203.0.113.21'), awg('b', '203.0.113.22')];
      final exit = going(awg('x', '198.51.100.7'), [
        at(hops.first).keeping(kept),
        at(hops.last),
      ]);

      final config = _config(buildTunnelConfig(exit, servers: [exit, ...hops]));

      expect(nested(config), isNot(contains('stayRanges')));
      expect(nested(nested(config))['stayRanges'], kept.packedRanges);
    });

    test('an XRay session sends it out by a rule of its own', () {
      final hops = [
        awg('a', '203.0.113.21'),
        awg('b', '203.0.113.22'),
        xray('c', '203.0.113.23'),
      ];
      final exit = going(xray('x', '198.51.100.7'), [
        at(hops[0]).keeping(kept),
        at(hops[1]),
        at(hops[2]).keeping(kept),
      ]);

      final config = _config(buildTunnelConfig(exit, servers: [exit, ...hops]));
      final first = nested(nested(config));
      final data = config['xray_config_data']! as Map<String, Object?>;
      final routing =
          (jsonDecode(data['config']! as String)
                  as Map<String, Object?>)['routing']!
              as Map<String, Object?>;
      final leaving = [
        for (final rule in routing['rules']! as List)
          if ((rule as Map<String, Object?>)['ip'] case ['192.0.2.0/24'])
            rule['outboundTag'],
      ];
      final way = outboundsOf(config)
          .singleWhere((outbound) => outbound['tag'] == 'chain-stay~1');

      expect(leaving, ['chain-stay~1', 'entry']);
      expect(first['hostName'], '203.0.113.21');
      expect(first, isNot(contains('stayRanges')));
      expect(
        way['settings'],
        containsPair('port', (first['door']! as Map)['port']),
      );
      expect(way['targetStrategy'], 'UseIP');
    });

    test('a server that cannot let it out refuses the connection', () {
      final hops = [awg('a', '203.0.113.21'), xray('b', '203.0.113.22')];
      for (final keeping in [0, 1]) {
        final exit = going(awg('x', '198.51.100.7'), [
          for (final (index, hop) in hops.indexed)
            index == keeping ? at(hop).keeping(kept) : at(hop),
        ]);

        expect(
          buildTunnelConfig(exit, servers: [exit, ...hops]),
          refused(ConfigFailureReason.chainStayUnreachable),
        );
      }
    });

    test('XRay servers apart refuse the connection', () {
      final hops = [xray('a', '203.0.113.21'), awg('b', '203.0.113.22')];
      final exit = going(xray('x', '198.51.100.7'), [...hops.map(at)]);

      expect(
        buildTunnelConfig(exit, servers: [exit, ...hops]),
        refused(ConfigFailureReason.chainSplitsXray),
      );
    });

    test('a server gone from the middle refuses the connection', () {
      final first = awg('a', '203.0.113.21');
      final exit = going(awg('x', '198.51.100.7'), [
        at(first),
        at(awg('b', '203.0.113.22')),
      ]);

      expect(
        buildTunnelConfig(exit, servers: [exit, first]),
        refused(ConfigFailureReason.chainEntryMissing),
      );
    });

    test('an entry that chains with nothing refuses the connection', () {
      final exit = awg(
        'x',
        '198.51.100.7',
        through: const ClientEntry(serverId: 'e', container: 'amnezia-openvpn'),
      );
      final entry = decodeServer(id: 'e', json: openVpnServerJson());

      expect(
        buildTunnelConfig(exit, servers: [exit, entry]),
        refused(ConfigFailureReason.chainEntryMissing),
      );
    });

    test('a direct session carries no entry', () {
      final server = awg('x', '198.51.100.7');

      expect(
        _config(buildTunnelConfig(server, servers: [server])),
        isNot(contains(ConfigKeys.clientEntry)),
      );
    });
  });

  group('a session the system raises', () {
    Server ipsec(Map<String, Object?> client) => decodeServer(
      id: 'a',
      json: ikev2ServerJson(client, name: 'IKEv2'),
    );

    final Server original = ipsec({
      'hostName': 'vpn.example.com',
      'userName': 'k3x9z1q2w8e7r6t5',
      'cert': 'MIIB',
      'password': '',
    });

    Object? refusalOf(Result<Map<String, Object?>> result) => switch (result) {
      Failure(:final failure) => failure,
      Success() => null,
    };

    test('carries the access in one spelling whatever the half called it', () {
      final config = _config(buildTunnelConfig(original));

      expect(config['protocol'], 'ikev2');
      expect(config['ikev2_config_data'], <String, Object?>{
        'hostName': 'vpn.example.com',
        'exclude_local_routes': false,
        'auth': 'certificate',
        'bundle': 'MIIB',
        'bundle_password': '',
        'local_id': 'k3x9z1q2w8e7r6t5',
      });
    });

    test('keeps the local network outside when it is bypassed', () {
      final data =
          _config(
                buildTunnelConfig(
                  ipsec({
                    'hostName': '203.0.113.5',
                    'auth': 'psk',
                    'psk': 'shared',
                    'local_id': 'phone',
                  }),
                  bypassLocalNetwork: true,
                  mtu: 1400,
                ),
              )['ikev2_config_data']!
              as Map<String, Object?>;

      expect(data['exclude_local_routes'], isTrue);
      expect(data['mtu'], '1400');
      expect(data['auth'], 'psk');
    });

    test('is refused on a device the system cannot raise it on', () {
      expect(
        refusalOf(buildTunnelConfig(original, ikev2Available: false)),
        const ConfigFailure(ConfigFailureReason.ikev2Unavailable),
      );
      expect(
        refusalOf(buildTunnelConfig(original, onDesktop: true)),
        const ConfigFailure(ConfigFailureReason.unsupportedProtocol),
      );
    });

    test('is no proxy port', () {
      expect(
        refusalOf(
          buildTunnelConfig(
            original,
            proxy: const ProxyProfile(
              mode: ProxyMode.loopback,
              port: 1081,
              user: 'someone',
              password: 'secret',
            ),
          ),
        ),
        const ConfigFailure(ConfigFailureReason.systemTunnelAsProxy),
      );
    });
  });

  group('the location the device is put at', () {
    Server flagged(String country) => decodeServer(
      id: 'a',
      json: amneziaServerJson(),
    ).copyWith(icon: FlagIcon(country));

    Object? locationOf(Map<String, Object?> config) =>
        config[ConfigKeys.locationOverride];

    test('is the capital of the country the flag names', () {
      final config = _config(
        buildTunnelConfig(flagged('de'), overrideLocation: true),
      );

      expect(locationOf(config), <String, Object?>{
        'latitude': 52.5238,
        'longitude': 13.3996,
      });
    });

    test('is read off the name when the icon is no flag', () {
      final server = decodeServer(
        id: 'a',
        json: amneziaServerJson(),
      ).copyWith(name: '🇫🇷 Paris');

      final config = _config(buildTunnelConfig(server, overrideLocation: true));

      expect(locationOf(config), <String, Object?>{
        'latitude': 48.8581,
        'longitude': 2.353,
      });
    });

    test('is absent unless asked for', () {
      final config = _config(buildTunnelConfig(flagged('de')));

      expect(config.containsKey(ConfigKeys.locationOverride), isFalse);
    });

    test('is absent for a server whose country is unknown', () {
      for (final server in [
        decodeServer(id: 'a', json: amneziaServerJson()),
        flagged('eu'),
      ]) {
        final config = _config(
          buildTunnelConfig(server, overrideLocation: true),
        );

        expect(
          config.containsKey(ConfigKeys.locationOverride),
          isFalse,
          reason: server.country,
        );
      }
    });

    test('is absent on the desktop and through a proxy port', () {
      final desktop = _config(
        buildTunnelConfig(
          flagged('de'),
          overrideLocation: true,
          onDesktop: true,
        ),
      );
      final proxied = _config(
        buildTunnelConfig(
          flagged('de'),
          overrideLocation: true,
          proxy: const ProxyProfile(
            mode: ProxyMode.loopback,
            port: 1081,
            user: 'someone',
            password: 'secret',
          ),
        ),
      );

      expect(desktop.containsKey(ConfigKeys.locationOverride), isFalse);
      expect(proxied.containsKey(ConfigKeys.locationOverride), isFalse);
    });

    test('is where a chain comes out, not where it enters', () {
      final entry = decodeServer(id: 'a', json: xrayIssuedServerJson());
      final chained = entry
          .withContainer(
            entry.containers.single.copyWith(
              multihopExit: const MultihopExit(
                serverId: 'b',
                container: 'amnezia-xray',
              ),
            ),
          )
          .copyWith(icon: const FlagIcon('de'));
      final exit = decodeServer(
        id: 'b',
        json: xrayIssuedServerJson(),
      ).copyWith(icon: const FlagIcon('fi'));

      final config = _config(
        buildTunnelConfig(
          chained,
          servers: [chained, exit],
          overrideLocation: true,
        ),
      );

      expect(locationOf(config), <String, Object?>{
        'latitude': 60.1638,
        'longitude': 24.9325,
      });
    });
  });

  group('the proxy block', () {
    test('is absent for a session that raises an adapter', () {
      final config = _config(
        buildTunnelConfig(decodeServer(id: 'a', json: amneziaServerJson())),
      );

      expect(config.containsKey(ConfigKeys.proxy), isFalse);
    });

    test('makes the session a port without changing anything else', () {
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: amneziaServerJson()),
          proxy: const ProxyProfile(
            mode: ProxyMode.loopback,
            port: 1081,
            user: 'someone',
            password: 'secret',
          ),
        ),
      );

      expect(config['protocol'], 'awg');
      expect(config[ConfigKeys.proxy], <String, Object?>{
        'mode': 'loopback',
        'port': 1081,
        'user': 'someone',
        'password': 'secret',
        'rules': true,
      });
    });

    // Leaving the block out would raise the tunnel in place of the port.
    test('refuses a mode that is on without a user or a password', () {
      const complete = ProxyProfile(
        mode: ProxyMode.loopback,
        user: 'someone',
        password: 'secret',
      );
      for (final proxy in [
        complete.copyWith(user: ''),
        complete.copyWith(password: ''),
        complete.copyWith(mode: ProxyMode.share, user: '', password: ''),
      ]) {
        expect(
          switch (buildTunnelConfig(
            decodeServer(id: 'a', json: amneziaServerJson()),
            proxy: proxy,
          )) {
            Failure(:final failure) => failure,
            Success() => null,
          },
          const ConfigFailure(ConfigFailureReason.proxyIncomplete),
          reason: '$proxy',
        );
      }
    });

    test('a mode switched off raises the tunnel whatever it kept', () {
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: amneziaServerJson()),
          proxy: const ProxyProfile(user: 'someone'),
        ),
      );

      expect(config.containsKey(ConfigKeys.proxy), isFalse);
    });
  });

  group('the names answered here', () {
    Object? carried(
      Map<String, Object?> server, {
      bool systemDns = false,
      bool onDesktop = true,
      ProxyProfile proxy = ProxyProfile.disabled,
    }) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: server),
        policy: TrafficPolicy(
          systemDns: systemDns,
          dnsRecords: const [
            DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40'),
            DnsRecord(name: 'six.stand.example', ipv6: '2001:db8::41'),
            DnsRecord(
              name: 'off.stand.example',
              ipv4: '192.0.2.42',
              enabled: false,
            ),
          ],
        ),
        routesNames: true,
        onDesktop: onDesktop,
        proxy: proxy,
      ),
    )[ConfigKeys.dnsRecords];

    test('go to the engines of AmneziaWG, the switched off left out', () {
      for (final onDesktop in [true, false]) {
        expect(carried(amneziaServerJson(), onDesktop: onDesktop), [
          {'name': 'api.stand.example', 'ipv4': '192.0.2.40'},
          {'name': 'six.stand.example', 'ipv6': '2001:db8::41'},
        ]);
      }
    });

    test('stay out of a session that cannot answer with them', () {
      expect(carried(xrayIssuedServerJson()), isNull);
      expect(carried(amneziaServerJson(), systemDns: true), isNull);
      expect(
        carried(
          amneziaServerJson(),
          proxy: const ProxyProfile(
            mode: ProxyMode.loopback,
            port: 1081,
            user: 'someone',
            password: 'secret',
          ),
        ),
        isNull,
      );
    });
  });

  group('the network\'s DNS', () {
    final asked = TrafficPolicy(
      systemDns: true,
      dnsTransport: DnsTransport.https,
      rulesEnabled: true,
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.geoip,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
      ],
      resolverRules: [
        ResolverRule(
          kind: RuleKind.zone,
          value: 'corp.example',
          resolver: '10.0.0.53',
        ),
      ],
    );

    Map<String, Object?> raised({
      bool onDesktop = true,
      ProxyProfile proxy = ProxyProfile.disabled,
    }) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: amneziaServerJson()),
        policy: asked,
        routesNames: true,
        onDesktop: onDesktop,
        proxy: proxy,
      ),
    );

    test('reaches the desktop service with plain DNS', () {
      final config = raised();

      expect(config[ConfigKeys.systemDns], isTrue);
      expect(config['dnsTransport'], 'plain');
    });

    test('takes the names and the resolver rules out, not the countries', () {
      final config = raised();

      expect(config['domainRules'], [
        {'kind': 'geoip', 'value': 'ru', 'direction': 'bypass'},
      ]);
      expect(config.containsKey(SplitTunnelKeys.resolverRules), isFalse);
    });

    test('a phone keeps its own resolvers whatever the policy says', () {
      final config = raised(onDesktop: false);

      expect(config.containsKey(ConfigKeys.systemDns), isFalse);
    });

    test('a proxy session resolves with the config\'s servers', () {
      final config = raised(
        proxy: const ProxyProfile(
          mode: ProxyMode.loopback,
          port: 1081,
          user: 'someone',
          password: 'secret',
        ),
      );

      expect(config.containsKey(ConfigKeys.systemDns), isFalse);
      expect(config['dnsTransport'], 'https');
    });
  });
}
