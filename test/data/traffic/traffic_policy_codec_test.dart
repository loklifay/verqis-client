import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/domain/traffic/traffic_selector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('groups and the rules filed under them read back as themselves', () {
    final policy = TrafficPolicy(
      groups: [
        RuleGroup(id: 'g1', name: 'Work'),
        RuleGroup(id: 'g2', name: 'Streaming', enabled: false),
      ],
      rules: [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'intranet.example',
          direction: RuleDirection.tunnel,
          groupId: 'g1',
        ),
        TrafficRule(
          kind: RuleKind.domain,
          value: 'example.ru',
          direction: RuleDirection.bypass,
        ),
      ],
    );

    final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

    expect(decoded.groups, hasLength(2));
    expect(decoded.groups.last.enabled, isFalse);
    expect(decoded.rulesOf('g1').single.value, 'intranet.example');
    expect(decoded.ungroupedRules.single.value, 'example.ru');
  });

  test('a selector and what points at it read back as themselves', () {
    const streaming = TrafficSelector(
      id: 's1',
      name: 'Streaming',
      mode: SelectorMode.manual,
      serverIds: ['ny', 'fra'],
      autoPick: SelectorAutoPick.dynamic,
      probeUrl: 'https://example.com/204',
      match: SelectorMatch.all,
      appPackages: ['com.example.tv'],
      appPaths: [r'C:\Apps\tv.exe'],
    );
    final policy = TrafficPolicy(
      selectors: const [streaming],
      groups: [RuleGroup(id: 'g1', name: 'Video', selectorId: 's1')],
      rules: [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'video.example',
          direction: RuleDirection.tunnel,
          selectorId: 's1',
        ),
      ],
    );

    final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

    expect(decoded.selectors, [streaming]);
    expect(decoded.groups.single.selectorId, 's1');
    expect(decoded.rules.single.selectorId, 's1');
  });

  test('a selector mode a newer build wrote reads as the default', () {
    final stored = encodeTrafficPolicy(
      TrafficPolicy(
        selectors: const [TrafficSelector(id: 's1', name: 'A')],
      ),
    );
    final selectors = stored['selectors']! as List<Object?>;
    (selectors.single! as Map<String, Object?>)['mode'] = 'roundRobin';

    final decoded = decodeTrafficPolicy(stored);

    expect(decoded.selectors.single.mode, SelectorMode.auto);
  });

  test('the icon of a category reads back as itself, and none as none', () {
    final policy = TrafficPolicy(
      groups: [
        RuleGroup(id: 'g1', name: 'Work', icon: SymbolIcon(IconSymbol.work)),
        RuleGroup(id: 'g2', name: 'Plain'),
      ],
      appGroups: [AppGroup(id: 'a1', name: 'Banks', icon: FlagIcon('kz'))],
    );

    final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

    expect(decoded.groups.first.icon, const SymbolIcon(IconSymbol.work));
    expect(decoded.groups.last.icon, isNull);
    expect(decoded.appGroups.single.icon, const FlagIcon('kz'));
  });

  /// A document written before categories existed has no groups key at all.
  test(
    'a policy without groups reads as one where every rule stands alone',
    () {
      final stored = encodeTrafficPolicy(
        TrafficPolicy(
          rules: [
            TrafficRule(
              kind: RuleKind.domain,
              value: 'example.ru',
              direction: RuleDirection.tunnel,
            ),
          ],
        ),
      )..remove('groups');

      final decoded = decodeTrafficPolicy(stored);

      expect(decoded.groups, isEmpty);
      expect(decoded.ungroupedRules, hasLength(1));
      expect(decoded.activeRules, hasLength(1));
    },
  );

  test('a policy reads back as itself', () {
    final policy = TrafficPolicy(
      rulesEnabled: true,
      defaultDirection: RuleDirection.bypass,
      rules: [
        const TrafficRule(
          kind: RuleKind.domain,
          value: 'bank.xn--p1ai',
          direction: RuleDirection.tunnel,
        ),
        const TrafficRule(
          kind: RuleKind.geosite,
          value: 'category-ads-all',
          direction: RuleDirection.block,
          enabled: false,
        ),
      ],
      appsEnabled: true,
      appsMode: AppsMode.onlyListed,
      appPackages: const ['org.mozilla.firefox'],
      appPaths: const [r'C:\Program Files\Bank\bank.exe'],
      strictSplitTunnel: false,

      killSwitch: KillSwitchMode.strict,
      exhaustionOpensNetwork: false,
      allowedDnsServers: const ['1.1.1.1'],
      invisibleOnLan: true,
    );

    final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

    expect(decoded.rulesEnabled, isTrue);
    expect(decoded.defaultDirection, RuleDirection.bypass);
    expect(decoded.rules, hasLength(2));
    expect(decoded.rules.first.value, 'bank.xn--p1ai');
    expect(decoded.rules.last.enabled, isFalse);
    expect(decoded.rules.last.direction, RuleDirection.block);
    expect(decoded.appsMode, AppsMode.onlyListed);
    expect(decoded.appPackages, ['org.mozilla.firefox']);
    expect(decoded.appPaths, [r'C:\Program Files\Bank\bank.exe']);
    expect(decoded.strictSplitTunnel, isFalse);

    expect(decoded.killSwitch, KillSwitchMode.strict);
    expect(decoded.exhaustionOpensNetwork, isFalse);
    expect(decoded.allowedDnsServers, ['1.1.1.1']);
    expect(decoded.invisibleOnLan, isTrue);
  });

  test('blocked apps come back as they went out', () {
    final policy = TrafficPolicy(
      appPackages: ['org.mozilla.firefox'],
      blockedAppPackages: ['com.example.game'],
      blockedAppPaths: [r'C:\Games\game.exe'],
      appGroups: [AppGroup(id: 'a1', name: 'Games')],
      appGroupOf: {'com.example.game': 'a1'},
    );

    final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

    expect(decoded.blockedAppPackages, ['com.example.game']);
    expect(decoded.blockedAppPaths, [r'C:\Games\game.exe']);
    expect(decoded.appGroupOf, {'com.example.game': 'a1'});
  });

  test('a blocked app keeps its network, one no longer blocked or unknown '
      'drops it', () {
    final policy = TrafficPolicy(
      blockedAppPackages: ['com.example.game'],
      blockedAppNetworks: {'com.example.game': AppBlockNetwork.cellular},
    );
    expect(
      decodeTrafficPolicy(encodeTrafficPolicy(policy)).blockedAppNetworks,
      {'com.example.game': AppBlockNetwork.cellular},
    );

    final decoded = decodeTrafficPolicy(<String, Object?>{
      PolicyKeys.blockedAppPackages: ['com.example.game', 'com.example.video'],
      PolicyKeys.blockedAppNetworks: {
        'com.example.game': 'satellite',
        'com.example.video': 'wifi',
        'com.example.gone': 'cellular',
      },
    });
    expect(decoded.blockedAppNetworks, {
      'com.example.video': AppBlockNetwork.wifi,
    });
  });

  test('a blocked app keeps its pause, one no longer blocked drops it', () {
    final until = DateTime.utc(2026, 11, 15, 12, 15);
    final policy = TrafficPolicy(
      blockedAppPackages: const ['com.example.game'],
      blockedAppPaths: const [r'C:\Games\game.exe'],
      blockedAppPauses: {
        'com.example.game': until,
        r'C:\Games\game.exe': until,
      },
    );
    expect(decodeTrafficPolicy(encodeTrafficPolicy(policy)).blockedAppPauses, {
      'com.example.game': until,
      r'C:\Games\game.exe': until,
    });

    final decoded = decodeTrafficPolicy(<String, Object?>{
      PolicyKeys.blockedAppPackages: ['com.example.game'],
      PolicyKeys.blockedAppPauses: {
        'com.example.game': 'soon',
        'com.example.gone': until.millisecondsSinceEpoch,
      },
    });
    expect(decoded.blockedAppPauses, isEmpty);
  });

  test('the notices of refused apps are kept, and off by default', () {
    final policy = TrafficPolicy(blockedAppsNotify: true);
    expect(
      decodeTrafficPolicy(encodeTrafficPolicy(policy)).blockedAppsNotify,
      isTrue,
    );
    expect(
      decodeTrafficPolicy(const <String, Object?>{}).blockedAppsNotify,
      isFalse,
    );
  });

  test('the switch for new apps keeps its moment, and a mark only a blocked '
      'app', () {
    final since = DateTime.utc(2026, 11, 15, 12);
    final policy = TrafficPolicy(
      blockedAppPackages: const ['com.example.game'],
      blockNewAppsSince: since,
      newlyBlockedApps: const ['com.example.game'],
    );
    final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));
    expect(decoded.blockNewAppsSince, since);
    expect(decoded.newlyBlockedApps, ['com.example.game']);

    final stray = decodeTrafficPolicy(<String, Object?>{
      PolicyKeys.blockNewAppsSince: 'soon',
      PolicyKeys.newlyBlockedApps: ['com.example.gone'],
    });
    expect(stray.blockNewAppsSince, isNull);
    expect(stray.newlyBlockedApps, isEmpty);
  });

  test('an app a document both chooses and blocks stays blocked', () {
    final decoded = decodeTrafficPolicy(<String, Object?>{
      PolicyKeys.appPackages: ['com.example.game', 'ru.example.bank'],
      PolicyKeys.appPaths: [r'C:\Games\Game.exe'],
      PolicyKeys.blockedAppPackages: ['com.example.game'],
      PolicyKeys.blockedAppPaths: [r'c:\games\game.exe'],
    });

    expect(decoded.appPackages, ['ru.example.bank']);
    expect(decoded.appPaths, isEmpty);
    expect(decoded.blockedAppPackages, ['com.example.game']);
  });

  test('an empty document is an empty policy, not an error', () {
    final decoded = decodeTrafficPolicy(const {});

    expect(decoded.rulesEnabled, isFalse);
    expect(decoded.rules, isEmpty);
    expect(decoded.killSwitch, KillSwitchMode.off);
    expect(decoded.exhaustionOpensNetwork, isTrue);
    expect(decoded.invisibleOnLan, isFalse);
    // On by default, so a policy stored before the feature existed is guarded.
    expect(decoded.strictSplitTunnel, isTrue);
  });

  test('the favorites read back, and what is not a name or an address is '
      'dropped', () {
    final policy = TrafficPolicy(favorites: ['example.com', '198.51.100.7']);

    expect(
      decodeTrafficPolicy(encodeTrafficPolicy(policy)).favorites,
      policy.favorites,
    );
    expect(
      decodeTrafficPolicy(<String, Object?>{
        'favorites': <Object?>['not a name', 'example.com', 42],
      }).favorites,
      ['example.com'],
    );
    expect(
      encodeTrafficPolicy(TrafficPolicy.empty),
      isNot(contains('favorites')),
    );
  });

  test('a control route reads back beside its favorite alone', () {
    final policy = TrafficPolicy(
      favorites: ['example.com', '*.example.org'],
      controlRoutes: const {
        'example.com': RuleDirection.bypass,
        '*.example.org': RuleDirection.tunnel,
      },
      checksListUpdates: false,
    );

    final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));
    expect(decoded.controlRoutes, policy.controlRoutes);
    expect(decoded.checksListUpdates, isFalse);
    expect(
      decodeTrafficPolicy(<String, Object?>{
        'favorites': <Object?>['example.com', 'example.org'],
        'controlRoutes': <String, Object?>{
          'example.com': 'bypassDpi',
          'example.org': 'sideways',
          'gone.example': 'tunnel',
        },
      }).controlRoutes,
      {'example.com': RuleDirection.bypass},
    );
    expect(
      encodeTrafficPolicy(TrafficPolicy.empty),
      isNot(contains('controlRoutes')),
    );
    expect(decodeTrafficPolicy(const {}).checksListUpdates, isTrue);
  });

  test('a rule without a kind or a value is dropped', () {
    final decoded = decodeTrafficPolicy(<String, Object?>{
      'rules': <Object?>[
        <String, Object?>{'kind': 'nonsense', 'value': 'ru'},
        <String, Object?>{'kind': 'ip'},
        <String, Object?>{'kind': 'ip', 'value': '198.51.100.0/24'},
      ],
    });

    expect(decoded.rules.single.value, '198.51.100.0/24');
  });

  test('a rule held to a protocol and ports reads back as itself', () {
    final rule = TrafficRule(
      kind: RuleKind.zone,
      value: 'youtube.com',
      direction: RuleDirection.block,
      flow: FlowCondition.of(
        network: RuleNetwork.udp,
        ports: parseRulePorts('443').ranges,
      ),
    );
    final decoded = decodeTrafficPolicy(
      encodeTrafficPolicy(TrafficPolicy(rules: [rule])),
    );

    expect(decoded.rules.single, rule);
    expect(decoded.rules.single.flow?.isQuic, isTrue);
  });

  test('a rule whose condition does not read is dropped, not widened', () {
    final decoded = decodeTrafficPolicy(<String, Object?>{
      'rules': <Object?>[
        <String, Object?>{'kind': 'zone', 'value': 'a.ru', 'ports': '70000'},
        <String, Object?>{'kind': 'zone', 'value': 'b.ru', 'network': 'sctp'},
        <String, Object?>{'kind': 'zone', 'value': 'c.ru', 'network': 'tcp'},
      ],
    });

    expect(decoded.rules.single.value, 'c.ru');
  });

  test('a name reads back without the snapshot it was stored with', () {
    final decoded = decodeTrafficPolicy(<String, Object?>{
      'rules': <Object?>[
        <String, Object?>{
          'kind': 'domain',
          'value': 'example.ru',
          'addresses': <Object?>['198.51.100.7'],
          'resolvedAt': '2026-08-23T12:00:00.000Z',
        },
      ],
    });

    expect(decoded.rules.single.value, 'example.ru');
    expect(
      encodeTrafficPolicy(decoded).toString(),
      allOf(isNot(contains('198.51.100.7')), isNot(contains('resolvedAt'))),
    );
  });

  // A path has a separator in it, a package name never has one.
  test('a single list from an older build is sorted into the two', () {
    final decoded = decodeTrafficPolicy(<String, Object?>{
      'apps': <Object?>[
        'org.mozilla.firefox',
        r'C:\Program Files\Bank\bank.exe',
        '/usr/bin/firefox',
      ],
    });

    expect(decoded.appPackages, ['org.mozilla.firefox']);
    expect(decoded.appPaths, [
      r'C:\Program Files\Bank\bank.exe',
      '/usr/bin/firefox',
    ]);
  });

  test('app groups read back, and a filing under a group gone is dropped', () {
    final decoded = decodeTrafficPolicy(
      encodeTrafficPolicy(
        TrafficPolicy(
          appPackages: ['ru.example.bank', 'ru.example.shop'],
          appGroups: [AppGroup(id: 'a1', name: 'Banks', enabled: false)],
          appGroupOf: {
            'ru.example.bank': 'a1',
            'ru.example.shop': 'gone',
            'ru.example.profile': 'a1',
          },
        ),
      ),
    );

    expect(decoded.appGroups.single.name, 'Banks');
    expect(decoded.appGroups.single.enabled, isFalse);
    expect(decoded.appGroupOf, {
      'ru.example.bank': 'a1',
      'ru.example.profile': 'a1',
    });
    expect(decoded.activeAppPackages, ['ru.example.shop']);
  });

  test('a program stored with forward slashes reads back as one path', () {
    final decoded = decodeTrafficPolicy(<String, Object?>{
      'appPaths': <Object?>[
        'C:/Program Files/Bank/bank.exe',
        r'C:\Program Files\Bank\bank.exe',
        '/usr/bin/firefox',
      ],
    });

    expect(decoded.appPaths, [
      r'C:\Program Files\Bank\bank.exe',
      '/usr/bin/firefox',
    ]);
  });

  group('settings written by the original', () {
    test('«all sites» and no settings at all both mean the tunnel', () {
      expect(
        decodeLegacyPolicy(const <String, Object?>{}).defaultDirection,
        RuleDirection.tunnel,
      );
      expect(
        decodeLegacyPolicy(const <String, Object?>{'Conf/routeMode': 0})
            .defaultDirection,
        RuleDirection.tunnel,
      );
    });

    test('«only these sites» becomes a default of past the tunnel', () {
      final decoded = decodeLegacyPolicy(<String, Object?>{
        'Conf/sitesSplitTunnelingEnabled': true,
        'Conf/routeMode': 1,
        'Conf/ForwardSites': <String, Object?>{
          'example.ru': <Object?>['198.51.100.7'],
          '203.0.113.0/24': '',
        },
      });

      expect(decoded.rulesEnabled, isTrue);
      expect(decoded.defaultDirection, RuleDirection.bypass);
      expect(
        decoded.rules.map((rule) => rule.kind),
        containsAll(<RuleKind>[RuleKind.zone, RuleKind.ip]),
      );
      expect(
        encodeTrafficPolicy(decoded).toString(),
        isNot(contains('198.51.100.7')),
        reason: 'the original resolved the name; here it is matched as one',
      );
      expect(
        decoded.rules.firstWhere((rule) => rule.kind == RuleKind.ip).value,
        '203.0.113.0/24',
      );
      for (final rule in decoded.rules) {
        expect(rule.direction, RuleDirection.tunnel);
      }
    });

    test('«everything except these sites» is the other way round', () {
      final decoded = decodeLegacyPolicy(<String, Object?>{
        'Conf/routeMode': 2,
        'Conf/ExceptSites': <String, Object?>{'example.ru': ''},
      });

      expect(decoded.defaultDirection, RuleDirection.tunnel);
      expect(decoded.rules.single.direction, RuleDirection.bypass);
    });

    test('modes stored as text, as INI settings keep them, are read', () {
      final decoded = decodeLegacyPolicy(<String, Object?>{
        'Conf/sitesSplitTunnelingEnabled': 'true',
        'Conf/routeMode': '2',
        'Conf/ExceptSites': <String, Object?>{'example.ru': ''},
        'Conf/appsRouteMode': '1',
      });

      expect(decoded.rulesEnabled, isTrue);
      expect(decoded.rules.single.direction, RuleDirection.bypass);
      expect(decoded.appsMode, AppsMode.onlyListed);
    });

    test('applications and the kill switch come across too', () {
      final decoded = decodeLegacyPolicy(<String, Object?>{
        'Conf/appsSplitTunnelingEnabled': true,
        'Conf/appsRouteMode': 1,
        'Conf/ForwardApps': <Object?>[
          <String, Object?>{
            'appName': 'Firefox',
            'packageName': 'org.mozilla.firefox',
          },
          <String, Object?>{
            'appName': 'Bank',
            'appPath': r'C:\Program Files\Bank\bank.exe',
          },
        ],
        'Conf/strictKillSwitchEnabled': true,
        'Conf/allowedDnsServers': <Object?>['1.1.1.1'],
      });

      expect(decoded.appsEnabled, isTrue);
      expect(decoded.appsMode, AppsMode.onlyListed);
      expect(decoded.appPackages, ['org.mozilla.firefox']);
      expect(decoded.appPaths, [r'C:\Program Files\Bank\bank.exe']);
      expect(decoded.killSwitch, KillSwitchMode.strict);
      expect(decoded.allowedDnsServers, ['1.1.1.1']);
    });

    test('a program picked there is spelled the way Windows reads it', () {
      final decoded = decodeLegacyPolicy(<String, Object?>{
        'Conf/appsRouteMode': 1,
        'Conf/ForwardApps': <Object?>[
          <String, Object?>{
            'appName': 'bank.exe',
            'packageName': '',
            'appPath': 'C:/Program Files/Bank/bank.exe',
          },
        ],
      });

      expect(decoded.appPackages, isEmpty);
      expect(decoded.appPaths, [r'C:\Program Files\Bank\bank.exe']);
    });

    test('a document with nothing of either kind is an empty policy', () {
      expect(decodeLegacyPolicy(const {}).rules, isEmpty);
    });
  });

  group('where a bypassed name is resolved', () {
    test(
      'a policy that predates the switch reads as asking on the network',
      () {
        expect(decodeTrafficPolicy(const {}).resolveBypassLocally, isTrue);
        expect(TrafficPolicy.empty.resolveBypassLocally, isTrue);
      },
    );

    test('the answer survives a round trip either way', () {
      for (final asked in [true, false]) {
        final policy = TrafficPolicy.empty.copyWith(
          resolveBypassLocally: asked,
        );
        final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

        expect(decoded.resolveBypassLocally, asked, reason: '$asked');
      }
    });
  });

  group('the rules about which resolver answers', () {
    const ResolverRule inside = ResolverRule(
      kind: RuleKind.zone,
      value: 'corp.example',
      resolver: '10.0.0.53',
    );

    test('a rule survives a round trip with its switch', () {
      final policy = TrafficPolicy.empty.copyWith(
        resolverRules: [inside.copyWith(enabled: false)],
      );
      final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

      expect(decoded.resolverRules, [inside]);
      expect(decoded.resolverRules.single.resolver, '10.0.0.53');
      expect(decoded.resolverRules.single.enabled, isFalse);
      expect(decoded.activeResolverRules, isEmpty);
    });

    test('a row that is not a rule is dropped and the rest are kept', () {
      final decoded = decodeTrafficPolicy(<String, Object?>{
        'resolverRules': <Object?>[
          <String, Object?>{
            'kind': 'zone',
            'value': 'corp.example',
            'resolver': 'dns.corp.example',
          },
          <String, Object?>{
            'kind': 'zone',
            'value': 'corp.example',
            'resolver': '10.0.0.53',
          },
        ],
      });

      expect(decoded.resolverRules, [inside]);
    });

    test('a policy that predates them has none', () {
      expect(decodeTrafficPolicy(const {}).resolverRules, isEmpty);
    });
  });

  group('the names answered here', () {
    const record = DnsRecord(
      name: 'api.stand.example',
      ipv4: '192.0.2.40',
      ipv6: '2001:db8::40',
    );

    test('a record survives a round trip with its switch', () {
      final policy = TrafficPolicy.empty.copyWith(
        dnsRecords: [record.copyWith(enabled: false)],
      );
      final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

      expect(decoded.dnsRecords, [record.copyWith(enabled: false)]);
      expect(decoded.activeDnsRecords, isEmpty);
    });

    test('a row that cannot answer is dropped and the rest are kept', () {
      final decoded = decodeTrafficPolicy(<String, Object?>{
        'dnsRecords': <Object?>[
          <String, Object?>{'name': 'db.stand.example'},
          <String, Object?>{'name': 'printer.local', 'ipv4': '192.0.2.41'},
          <String, Object?>{
            'name': 'api.stand.example',
            'ipv4': '192.0.2.40',
            'ipv6': '2001:db8::40',
          },
          <String, Object?>{'name': 'api.stand.example', 'ipv4': '192.0.2.42'},
        ],
      });

      expect(decoded.dnsRecords, [record]);
    });

    test('a policy that predates them has none', () {
      expect(decodeTrafficPolicy(const {}).dnsRecords, isEmpty);
    });
  });

  group('the network\'s DNS', () {
    test('a policy that predates the switch keeps the tunnel\'s resolvers', () {
      expect(decodeTrafficPolicy(const {}).systemDns, isFalse);
    });

    test('the switch survives a round trip', () {
      final policy = TrafficPolicy.empty.copyWith(systemDns: true);

      expect(
        decodeTrafficPolicy(encodeTrafficPolicy(policy)).systemDns,
        isTrue,
      );
    });
  });

  group('the resolver a server runs', () {
    test('a policy that predates the switch asks it', () {
      expect(decodeTrafficPolicy(const {}).useAmneziaDns, isTrue);
    });

    test('the switch survives a round trip', () {
      final policy = TrafficPolicy.empty.copyWith(useAmneziaDns: false);

      expect(
        decodeTrafficPolicy(encodeTrafficPolicy(policy)).useAmneziaDns,
        isFalse,
      );
    });

    test('the switch of the original is read from its settings', () {
      expect(decodeLegacyPolicy(const {}).useAmneziaDns, isTrue);
      expect(
        decodeLegacyPolicy(const <String, Object?>{'Conf/useAmneziaDns': false})
            .useAmneziaDns,
        isFalse,
      );
    });
  });

  group('DNS only through the tunnel', () {
    test('a policy that predates the switch lets names past', () {
      expect(decodeTrafficPolicy(const {}).tunnelOnlyDns, isFalse);
    });

    test('the switch survives a round trip', () {
      final policy = TrafficPolicy.empty.copyWith(tunnelOnlyDns: true);

      expect(
        decodeTrafficPolicy(encodeTrafficPolicy(policy)).tunnelOnlyDns,
        isTrue,
      );
    });
  });

  test('moving stalled sites is off until asked for and survives a trip', () {
    expect(decodeTrafficPolicy(const {}).stalledToTunnel, isFalse);
    final policy = TrafficPolicy.empty.copyWith(stalledToTunnel: true);
    expect(
      decodeTrafficPolicy(encodeTrafficPolicy(policy)).stalledToTunnel,
      isTrue,
    );
  });

  group('STUN kept inside the tunnel', () {
    test('a policy that predates the switch keeps STUN inside', () {
      expect(decodeTrafficPolicy(const {}).stunInTunnel, isTrue);
    });

    test('the switch survives a round trip', () {
      final policy = TrafficPolicy.empty.copyWith(stunInTunnel: false);

      expect(
        decodeTrafficPolicy(encodeTrafficPolicy(policy)).stunInTunnel,
        isFalse,
      );
    });
  });

  group('networks named local by hand', () {
    test('survive a round trip', () {
      final policy = TrafficPolicy(extraLocalNetworks: ['100.64.5.0/24']);

      expect(
        decodeTrafficPolicy(encodeTrafficPolicy(policy)).extraLocalNetworks,
        ['100.64.5.0/24'],
      );
    });

    test('an entry that is not a subnet is dropped', () {
      expect(
        decodeTrafficPolicy(const {
          'extraLocalNetworks': ['100.64.5.9/24', 'office'],
        }).extraLocalNetworks,
        ['100.64.5.0/24'],
      );
    });

    test('what the form would refuse is dropped', () {
      expect(
        decodeTrafficPolicy(const {
          'extraLocalNetworks': [
            '0.0.0.0/0',
            '::/0',
            '64.0.0.0/7',
            '2000::/15',
            '192.168.7.0/24',
            '100.64.5.0/24',
            '100.64.5.0/24',
          ],
        }).extraLocalNetworks,
        ['100.64.5.0/24'],
      );
    });
  });

  group('local networks sent through the VPN', () {
    test('survive a round trip', () {
      final policy = TrafficPolicy(localNetworksInTunnel: ['10.20.0.0/16']);

      expect(
        decodeTrafficPolicy(encodeTrafficPolicy(policy)).localNetworksInTunnel,
        ['10.20.0.0/16'],
      );
    });

    test('what the form would refuse is dropped, against the networks named '
        'local beside them', () {
      expect(
        decodeTrafficPolicy(const {
          'extraLocalNetworks': ['100.64.5.0/24'],
          'localNetworksInTunnel': [
            '10.20.0.9/16',
            '100.64.5.128/25',
            '8.8.8.0/24',
            '10.20.1.0/24',
            'office',
          ],
        }).localNetworksInTunnel,
        ['10.20.0.0/16', '100.64.5.128/25'],
      );
    });
  });

  group('only the connected subnets', () {
    test('survive a round trip', () {
      final policy = TrafficPolicy(localNetworksConnectedOnly: true);

      expect(
        decodeTrafficPolicy(encodeTrafficPolicy(policy))
            .localNetworksConnectedOnly,
        isTrue,
      );
    });

    test('a policy that predates the choice takes the ranges whole', () {
      expect(decodeTrafficPolicy(const {}).localNetworksConnectedOnly, isFalse);
    });
  });

  group('networks behind a gateway', () {
    test('survive a round trip', () {
      final policy = TrafficPolicy(
        localNetworkRoutes: [
          LocalNetworkRoute(network: '10.50.0.0/16', gateway: '192.168.10.1'),
        ],
      );

      expect(
        decodeTrafficPolicy(encodeTrafficPolicy(policy)).localNetworkRoutes,
        policy.localNetworkRoutes,
      );
    });

    test('what the form would refuse is dropped and the rest normalized', () {
      expect(
        decodeTrafficPolicy(const {
          'localNetworkRoutes': [
            {'network': '10.50.0.9/16', 'gateway': '192.168.10.1'},
            {'network': '10.60.0.0/16', 'gateway': '10.60.0.1'},
            {'network': '10.70.0.0/16'},
            {'network': '10.50.0.0/16', 'gateway': '192.168.10.2'},
          ],
        }).localNetworkRoutes,
        const [
          LocalNetworkRoute(network: '10.50.0.0/16', gateway: '192.168.10.1'),
        ],
      );
    });
  });

  group('how the resolvers are reached', () {
    test('a policy that predates the choice is on the open transport', () {
      expect(decodeTrafficPolicy(const {}).dnsTransport, DnsTransport.plain);
      expect(TrafficPolicy.empty.dnsTransport, DnsTransport.plain);
    });

    test('each transport survives a round trip', () {
      for (final chosen in DnsTransport.values) {
        final policy = TrafficPolicy.empty.copyWith(dnsTransport: chosen);
        final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

        expect(decoded.dnsTransport, chosen, reason: chosen.name);
      }
    });

    /// The opposite of the service, which refuses the word.
    test('a word this build does not know reads as the open transport', () {
      final decoded = decodeTrafficPolicy(<String, Object?>{
        'dnsTransport': 'carrier-pigeon',
      });

      expect(decoded.dnsTransport, DnsTransport.plain);
    });
  });

  group('a category filled from a list', () {
    test('the address, the schedule and the last answer read back', () {
      final policy = TrafficPolicy(
        groups: [
          RuleGroup(
            id: 'g1',
            name: 'Public',
            source: RuleSource(
              url: 'https://example.org/list.txt',
              direction: RuleDirection.bypass,
              schedule: RuleSourceSchedule.weekly,
              viaTunnel: true,
              updatedAt: DateTime.utc(2026, 9, 6, 8, 30),
              failure: RuleSourceFailure.refused,
            ),
          ),
        ],
      );

      final source = decodeTrafficPolicy(encodeTrafficPolicy(policy))
          .groups
          .single
          .source!;
      expect(source.url, 'https://example.org/list.txt');
      expect(source.direction, RuleDirection.bypass);
      expect(source.schedule, RuleSourceSchedule.weekly);
      expect(source.viaTunnel, isTrue);
      expect(source.updatedAt, DateTime.utc(2026, 9, 6, 8, 30));
      expect(source.failure, RuleSourceFailure.refused);
    });

    test('an address this build refuses leaves the category standing', () {
      final decoded = decodeTrafficPolicy(<String, Object?>{
        'groups': <Object?>[
          <String, Object?>{
            'id': 'g1',
            'name': 'Public',
            'source': <String, Object?>{'url': 'http://example.org/list.txt'},
          },
        ],
      });

      expect(decoded.groups.single.name, 'Public');
      expect(decoded.groups.single.isFetched, isFalse);
    });

    test('a source that predates the switch is not tunnel-only', () {
      final decoded = decodeTrafficPolicy(<String, Object?>{
        'groups': <Object?>[
          <String, Object?>{
            'id': 'g1',
            'name': 'Public',
            'source': <String, Object?>{'url': 'https://example.org/list.txt'},
          },
        ],
      });

      expect(decoded.groups.single.source?.viaTunnel, isFalse);
    });

    test('the list files of the last fetch and their rule read back', () {
      final digest = 'a' * 64;
      final table = 'b' * 64;
      final policy = TrafficPolicy(
        groups: [
          RuleGroup(
            id: 'g1',
            name: 'Public',
            source: RuleSource(
              url: 'https://example.org/list.txt',
              direction: RuleDirection.bypass,
              lists: [
                RuleListFile(digest: digest, names: 3, zones: {3: 1, 2: 4}),
              ],
            ),
          ),
        ],
        rules: [
          TrafficRule(
            kind: RuleKind.list,
            value: digest,
            direction: RuleDirection.bypass,
            groupId: 'g1',
            table: table,
          ),
        ],
      );

      final decoded = decodeTrafficPolicy(encodeTrafficPolicy(policy));

      final file = decoded.groups.single.source!.lists.single;
      expect(file, RuleListFile(digest: digest, names: 3, zones: {2: 4, 3: 1}));
      expect(file.entries, 8);
      expect(decoded.ruleListFile(digest), file);
      expect(decoded.rules.single.kind, RuleKind.list);
      expect(decoded.rules.single.table, table);
    });

    test('a source that predates list files has none', () {
      final decoded = decodeTrafficPolicy(<String, Object?>{
        'groups': <Object?>[
          <String, Object?>{
            'id': 'g1',
            'name': 'Public',
            'source': <String, Object?>{'url': 'https://example.org/list.txt'},
          },
        ],
      });

      expect(decoded.groups.single.source?.lists, isEmpty);
    });

    test('a list rule that names no digest or holds to ports is dropped', () {
      final decoded = decodeTrafficPolicy(<String, Object?>{
        'rules': <Object?>[
          <String, Object?>{'kind': 'list', 'value': 'not-a-digest'},
          <String, Object?>{'kind': 'list', 'value': 'c' * 64, 'ports': '443'},
          <String, Object?>{'kind': 'list', 'value': 'd' * 64},
        ],
      });

      expect(decoded.rules.single.value, 'd' * 64);
    });

    test('a category filled by hand carries no source at all', () {
      final policy = TrafficPolicy(
        groups: [RuleGroup(id: 'g1', name: 'Work')],
      );

      expect(encodeTrafficPolicy(policy)['groups'], [
        <String, Object?>{'id': 'g1', 'name': 'Work', 'enabled': true},
      ]);
    });
  });

  test('a policy built flat and one built from its parts agree by default', () {
    expect(
      encodeTrafficPolicy(TrafficPolicy()),
      encodeTrafficPolicy(TrafficPolicy.empty),
    );
  });
}
