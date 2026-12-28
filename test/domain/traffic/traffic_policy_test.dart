import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy_edits.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/domain/traffic/traffic_selector.dart';
import 'package:flutter_test/flutter_test.dart';

const RuleGroup _work = RuleGroup(id: 'g1', name: 'Work');
const Duration _hour = Duration(hours: 1);

TrafficRule _rule(String value, {String? groupId, bool enabled = true}) =>
    TrafficRule(
      kind: RuleKind.domain,
      value: value,
      direction: RuleDirection.tunnel,
      enabled: enabled,
      groupId: groupId,
    );

void main() {
  test('a policy switched off has neither rules nor a default in force', () {
    final on = TrafficPolicy(
      rulesEnabled: true,
      defaultDirection: RuleDirection.bypass,
      rules: [_rule('a.example'), _rule('b.example', enabled: false)],
    );
    final off = on.copyWith(rulesEnabled: false);

    expect(on.rulesInForce.map((rule) => rule.value), ['a.example']);
    expect(on.defaultInForce, RuleDirection.bypass);
    expect(off.rulesInForce, isEmpty);
    expect(off.defaultInForce, RuleDirection.tunnel);
  });

  group('rules fetched again', () {
    RuleGroup listed(String id) => RuleGroup(
      id: id,
      name: id,
      source: RuleSource(
        url: 'https://lists.example/$id',
        direction: RuleDirection.tunnel,
      ),
    );
    final policy = TrafficPolicy(
      groups: [listed('first'), _work, listed('second')],
      rules: [
        _rule('a.example', groupId: 'first'),
        _rule('b.example', groupId: 'second'),
        _rule('own.example'),
        _rule('work.example', groupId: 'g1'),
      ],
    );

    test('keep their place among the lists, behind those added by hand', () {
      final again = policy.withSourceRules(listed('first'), [
        _rule('a.example'),
        _rule('c.example'),
      ]);

      expect(again.rules.map((rule) => rule.value), [
        'own.example',
        'work.example',
        'a.example',
        'c.example',
        'b.example',
      ]);
    });

    test('of an emptied list stand by the order of the categories', () {
      final emptied = policy.withoutFetchedLists();
      final again = emptied
          .withSourceRules(listed('second'), [_rule('b.example')])
          .withSourceRules(listed('first'), [_rule('a.example')]);

      expect(again.rules.map((rule) => rule.value), [
        'own.example',
        'work.example',
        'a.example',
        'b.example',
      ]);
    });
  });

  group('rule groups', () {
    test('a switched-off group holds back its rules and nothing else', () {
      final policy = TrafficPolicy(
        groups: const [RuleGroup(id: 'g1', name: 'Work', enabled: false)],
        rules: [
          _rule('intranet.example', groupId: 'g1'),
          _rule('example.ru'),
        ],
      );

      expect(policy.activeRules.map((rule) => rule.value), ['example.ru']);
    });

    test('the rules keep their own state while the group is off', () {
      final policy = TrafficPolicy(
        groups: const [_work],
        rules: [
          _rule('a.example', groupId: 'g1'),
          _rule('b.example', groupId: 'g1', enabled: false),
        ],
      );
      final off = policy.withGroup(_work.copyWith(enabled: false));

      expect(off.activeRules, isEmpty);
      expect(
        off.withGroup(_work.copyWith(enabled: true)).activeRules.single.value,
        'a.example',
      );
    });

    test('deleting a group takes its rules with it', () {
      final policy = TrafficPolicy(
        groups: const [_work],
        rules: [
          _rule('a.example', groupId: 'g1'),
          _rule('b.example'),
        ],
      );

      final without = policy.withoutGroup('g1');

      expect(without.groups, isEmpty);
      expect(without.rules.map((rule) => rule.value), ['b.example']);
    });

    test('a rule whose group is gone counts as ungrouped', () {
      final policy = TrafficPolicy(rules: [_rule('a.example', groupId: 'g1')]);

      expect(policy.activeRules, hasLength(1));
      expect(policy.ungroupedRules, hasLength(1));
    });

    test('rules are split by category in their stored order', () {
      final policy = TrafficPolicy(
        groups: const [
          _work,
          RuleGroup(id: 'g2', name: 'Home', enabled: false),
        ],
        rules: [
          _rule('a.example', groupId: 'g2'),
          _rule('b.example'),
          _rule('c.example', groupId: 'g1'),
          _rule('d.example', groupId: 'lost'),
          _rule('e.example', groupId: 'g2'),
        ],
      );

      final split = policy.rulesByGroup;

      expect(
        split.byGroup.map(
          (id, rules) => MapEntry(id, [for (final rule in rules) rule.value]),
        ),
        {
          'g2': ['a.example', 'e.example'],
          'g1': ['c.example'],
        },
      );
      expect(split.ungrouped.map((rule) => rule.value), [
        'b.example',
        'd.example',
      ]);
    });

    test('moving a rule between groups does not duplicate it', () {
      final policy = TrafficPolicy(
        groups: const [_work],
        rules: [_rule('a.example')],
      );

      final filed = policy.withRule(
        policy.rules.single.copyWith(groupId: 'g1'),
      );

      expect(filed.rules, hasLength(1));
      expect(filed.rulesOf('g1').single.value, 'a.example');
      expect(filed.rulesOf(null), isEmpty);
    });

    test('a group is renamed in place', () {
      final policy = TrafficPolicy(groups: const [_work]);

      final renamed = policy.withGroup(_work.copyWith(name: 'Office'));

      expect(renamed.groups.single.name, 'Office');
      expect(renamed.groups, hasLength(1));
    });
  });

  group('a policy that sends nothing into the tunnel', () {
    test('everything past the tunnel and no rule pointing back', () {
      expect(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
        ).nothingEntersTheTunnel,
        isTrue,
      );
    });

    test('one rule into the tunnel is enough to make it carry something', () {
      expect(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [
            TrafficRule(
              kind: RuleKind.domain,
              value: 'example.com',
              direction: RuleDirection.tunnel,
            ),
          ],
        ).nothingEntersTheTunnel,
        isFalse,
      );
    });

    test('a rule that does not act does not count as one that does', () {
      expect(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [
            TrafficRule(
              kind: RuleKind.domain,
              value: 'example.com',
              direction: RuleDirection.tunnel,
              enabled: false,
            ),
          ],
        ).nothingEntersTheTunnel,
        isTrue,
      );
    });

    test('a policy that is off is not a policy that empties the tunnel', () {
      expect(
        TrafficPolicy(defaultDirection: RuleDirection.bypass)
            .nothingEntersTheTunnel,
        isFalse,
      );
    });

    test('listed programs fill it on the desktop and not on the phone', () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        defaultDirection: RuleDirection.bypass,
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: ['org.example.browser'],
        appPaths: [r'C:\Apps\browser.exe'],
      );

      expect(policy.emptiesTunnel(onDesktop: true), isFalse);
      expect(policy.emptiesTunnel(onDesktop: false), isTrue);
    });
  });

  group('the selector a rule goes out through', () {
    TrafficRule rule({
      RuleDirection direction = RuleDirection.tunnel,
      String? selectorId,
      String? groupId,
    }) => TrafficRule(
      kind: RuleKind.domain,
      value: 'video.example',
      direction: direction,
      selectorId: selectorId,
      groupId: groupId,
    );

    final policy = TrafficPolicy(
      selectors: const [
        TrafficSelector(id: 'on', name: 'On'),
        TrafficSelector(id: 'off', name: 'Off', enabled: false),
      ],
      groups: [RuleGroup(id: 'g1', name: 'Video', selectorId: 'on')],
    );

    test('is the rule\'s own, or else its category\'s', () {
      expect(policy.selectorOf(rule(selectorId: 'on'))?.id, 'on');
      expect(policy.selectorOf(rule(groupId: 'g1'))?.id, 'on');
    });

    test('is none for a switched off, missing or non-tunnel one', () {
      expect(policy.selectorOf(rule(selectorId: 'off')), isNull);
      expect(policy.selectorOf(rule(selectorId: 'gone')), isNull);
      expect(
        policy.selectorOf(
          rule(direction: RuleDirection.bypass, selectorId: 'on'),
        ),
        isNull,
      );
    });
  });

  group('sending applications around the tunnel', () {
    const bank = 'ru.example.bank';
    const browser = 'org.example.browser';

    test('an application goes through the tunnel unless the list says', () {
      expect(
        TrafficPolicy.empty.sendsAppThroughTunnel(bank, onDesktop: false),
        isTrue,
      );
      expect(
        TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.allExceptListed,
          appPackages: [bank],
        ).sendsAppThroughTunnel(bank, onDesktop: false),
        isFalse,
      );
      expect(
        TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.onlyListed,
          appPackages: [browser],
        ).sendsAppThroughTunnel(bank, onDesktop: false),
        isFalse,
      );
    });

    test('an «only these» list with nothing to act on splits nothing', () {
      final empty = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
      );
      final off = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: [browser],
        appGroups: const [AppGroup(id: 'a1', name: 'Off', enabled: false)],
        appGroupOf: {browser: 'a1'},
      );
      final blocked = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: [browser],
        blockedAppPackages: [browser],
      );

      for (final policy in [empty, off, blocked]) {
        expect(policy.sendsAppThroughTunnel(bank, onDesktop: false), isTrue);
        expect(policy.appListActs(onDesktop: false), isFalse);
      }
      expect(blocked.sendsAppThroughTunnel(browser, onDesktop: false), isFalse);
    });

    test('an «only these» list that splits nothing is replaced', () {
      final empty = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
      );

      final bypassed = empty.withAppsBypassed({bank}, onDesktop: false);

      expect(bypassed.appsMode, AppsMode.allExceptListed);
      expect(bypassed.sendsAppThroughTunnel(bank, onDesktop: false), isFalse);
      expect(bypassed.sendsAppThroughTunnel(browser, onDesktop: false), isTrue);
      expect(
        empty.withAppListed(bank, onDesktop: false).appsMode,
        AppsMode.allExceptListed,
      );
    });

    test('an «all except» list gains the applications', () {
      final policy = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.allExceptListed,
        appPackages: [browser],
      ).withAppsBypassed({bank, browser}, onDesktop: false);

      expect(policy.appPackages, [browser, bank]);
    });

    test('an «only these» list that is on loses them', () {
      final policy = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: [bank, browser],
      ).withAppsBypassed({bank}, onDesktop: false);

      expect(policy.appsMode, AppsMode.onlyListed);
      expect(policy.appPackages, [browser]);
    });

    test('an «only these» list losing its last acting one turns round', () {
      final only = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: [bank, browser],
        appGroups: const [AppGroup(id: 'a1', name: 'Off', enabled: false)],
        appGroupOf: {browser: 'a1'},
      );

      final policy = only.withAppsBypassed({bank}, onDesktop: false);

      expect(policy.appsMode, AppsMode.allExceptListed);
      expect(policy.appPackages, [bank]);
      expect(policy.sendsAppThroughTunnel(bank, onDesktop: false), isFalse);
    });

    test('an «only these» list that is off is replaced', () {
      final off = TrafficPolicy(
        appsMode: AppsMode.onlyListed,
        appPackages: [browser],
      );

      final policy = off.withAppsBypassed({bank}, onDesktop: false);

      expect(off.bypassingAppsReplacesList(onDesktop: false), isTrue);
      expect(policy.appsEnabled, isTrue);
      expect(policy.appsMode, AppsMode.allExceptListed);
      expect(policy.appPackages, [bank]);
    });

    test('an «all except» list that is off keeps what it held', () {
      final off = TrafficPolicy(
        appsMode: AppsMode.allExceptListed,
        appPackages: [browser],
      );

      expect(off.bypassingAppsReplacesList(onDesktop: false), isFalse);
      expect(off.withAppsBypassed({bank}, onDesktop: false).appPackages, [
        browser,
        bank,
      ]);
    });
  });

  group('listing an application from the monitor', () {
    const bank = 'ru.example.bank';
    const browser = 'org.example.browser';
    const program = r'C:\Program Files\Browser\browser.exe';

    test('an «only these» list in force takes it in and lets it go', () {
      final only = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: [browser],
      );

      final listed = only.withAppListed(bank, onDesktop: false);
      expect(listed.appPackages, [browser, bank]);
      expect(listed.sendsAppThroughTunnel(bank, onDesktop: false), isTrue);

      final unlisted = listed.withAppsUnlisted({bank}, onDesktop: false);
      expect(unlisted.appPackages, [browser]);
    });

    test('a list not in force is turned on as «all except»', () {
      final listed = TrafficPolicy.empty.withAppListed(
        program,
        onDesktop: true,
      );

      expect(listed.appListInForce, isTrue);
      expect(listed.appsMode, AppsMode.allExceptListed);
      expect(listed.appPaths, [program]);
      expect(listed.appPackages, isEmpty);
    });

    test('a path is the program it names whatever its case', () {
      final excluding = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.allExceptListed,
        appPaths: [program],
      );
      final shouted = program.toUpperCase();

      expect(excluding.listedApp(shouted, onDesktop: true), program);
      expect(
        excluding.sendsAppThroughTunnel(shouted, onDesktop: true),
        isFalse,
      );
      expect(excluding.withAppListed(shouted, onDesktop: true).appPaths, [
        program,
      ]);
      expect(
        excluding.withAppsUnlisted({shouted}, onDesktop: true).appPaths,
        isEmpty,
      );
    });

    test('one package of a uid decides for the others', () {
      const group = [bank, browser];
      TrafficPolicy naming(
        AppsMode mode, {
        List<String> blocked = const [],
        List<String> listed = const [browser],
      }) => TrafficPolicy(
        appsEnabled: true,
        appsMode: mode,
        appPackages: listed,
        blockedAppPackages: blocked,
      );
      bool inTunnel(TrafficPolicy policy) =>
          policy.appRouting(onDesktop: false).sendsGroupThroughTunnel(group);

      expect(inTunnel(naming(AppsMode.onlyListed)), isTrue);
      expect(inTunnel(naming(AppsMode.allExceptListed)), isFalse);
      expect(
        inTunnel(naming(AppsMode.onlyListed, listed: const ['other'])),
        isFalse,
      );
      expect(
        inTunnel(naming(AppsMode.onlyListed, blocked: const [bank])),
        isFalse,
      );
      expect(inTunnel(TrafficPolicy.empty), isTrue);
    });

    test('a package is matched exactly', () {
      final excluding = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.allExceptListed,
        appPackages: [bank],
      );

      expect(excluding.listedApp(bank.toUpperCase(), onDesktop: false), isNull);
    });

    test('an app of a group switched off stays chosen and leaves the list', () {
      final excluding = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.allExceptListed,
        appPackages: [bank],
        appPaths: [program],
        appGroups: const [AppGroup(id: 'a1', name: 'Off', enabled: false)],
        appGroupOf: {bank: 'a1', program: 'a1'},
      );

      final phone = excluding.appRouting(onDesktop: false);
      expect(phone.isChosen(bank), isTrue);
      expect(phone.isChosen(bank.toUpperCase()), isFalse);
      expect(phone.isChosen(program), isFalse);
      expect(phone.sendsThroughTunnel(bank), isTrue);

      final desktop = excluding.appRouting(onDesktop: true);
      expect(desktop.isChosen(program.toUpperCase()), isTrue);
      expect(desktop.isChosen(bank), isFalse);
    });
  });

  group('an «only these» application list in force', () {
    const browser = 'org.example.browser';
    const path = r'C:\Program Files\Browser\browser.exe';

    test('the chosen platform list decides', () {
      final policy = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: [browser],
        appPaths: [path],
      );

      expect(policy.appsOnlyListed(onDesktop: false), isTrue);
      expect(policy.appsOnlyListed(onDesktop: true), isTrue);
    });

    test('a list of the other platform does not count', () {
      final androidOnly = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: [browser],
      );

      expect(androidOnly.appsOnlyListed(onDesktop: false), isTrue);
      expect(androidOnly.appsOnlyListed(onDesktop: true), isFalse);
    });

    test('off, empty or «all except» is not in force', () {
      expect(
        TrafficPolicy(
          appsMode: AppsMode.onlyListed,
          appPackages: [browser],
        ).appsOnlyListed(onDesktop: false),
        isFalse,
        reason: 'the switch is off',
      );
      expect(
        TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.onlyListed,
        ).appsOnlyListed(onDesktop: false),
        isFalse,
        reason: 'the list is empty',
      );
      expect(
        TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.allExceptListed,
          appPackages: [browser],
        ).appsOnlyListed(onDesktop: false),
        isFalse,
        reason: 'the mode is the other one',
      );
    });
  });

  group('taking a policy apart', () {
    const address = TrafficRule(
      kind: RuleKind.ip,
      value: '203.0.113.0/24',
      direction: RuleDirection.bypass,
    );

    test('a section is taken whole, and the others stay', () {
      final here = TrafficPolicy(
        rulesEnabled: true,
        rules: [_rule('here.example')],
        appPackages: const ['org.mozilla.firefox'],
        primaryDns: '1.1.1.1',
        killSwitch: KillSwitchMode.strict,
      );
      final there = TrafficPolicy(
        rules: [_rule('there.example')],
        appPackages: const ['com.example.bank'],
        primaryDns: '9.9.9.9',
      );

      final taken = here.withSectionsOf(there, {
        PolicySection.rules,
        PolicySection.dns,
      });

      expect(taken.rulesEnabled, isFalse);
      expect(taken.rules.single.value, 'there.example');
      expect(taken.primaryDns, '9.9.9.9');
      expect(taken.appPackages, ['org.mozilla.firefox']);
      expect(taken.killSwitch, KillSwitchMode.strict);
    });

    test(
      'the DNS of the network and the local networks move with sections',
      () {
        final here = TrafficPolicy(
          systemDns: true,
          tunnelOnlyDns: true,
          extraLocalNetworks: ['100.64.5.0/24'],
          localNetworksInTunnel: ['10.20.0.0/16'],
          localNetworksConnectedOnly: true,
          localNetworkRoutes: [
            LocalNetworkRoute(network: '10.50.0.0/16', gateway: '192.168.10.1'),
          ],
        );

        final kept = here.withSectionsOf(TrafficPolicy.empty, {
          PolicySection.apps,
        });
        final taken = here.withSectionsOf(TrafficPolicy.empty, {
          PolicySection.rules,
          PolicySection.dns,
        });

        expect(kept.systemDns, isTrue);
        expect(kept.tunnelOnlyDns, isTrue);
        expect(kept.extraLocalNetworks, ['100.64.5.0/24']);
        expect(kept.localNetworksInTunnel, ['10.20.0.0/16']);
        expect(kept.localNetworksConnectedOnly, isTrue);
        expect(kept.localNetworkRoutes, hasLength(1));
        expect(taken.systemDns, isFalse);
        expect(taken.tunnelOnlyDns, isFalse);
        expect(taken.extraLocalNetworks, isEmpty);
        expect(taken.localNetworksInTunnel, isEmpty);
        expect(taken.localNetworksConnectedOnly, isFalse);
        expect(taken.localNetworkRoutes, isEmpty);
      },
    );

    test('STUN kept inside the tunnel moves with the rules', () {
      final here = TrafficPolicy(stunInTunnel: false);

      expect(
        here.withSectionsOf(TrafficPolicy.empty, {
          PolicySection.dns,
        }).stunInTunnel,
        isFalse,
      );
      expect(
        here.withSectionsOf(TrafficPolicy.empty, {
          PolicySection.rules,
        }).stunInTunnel,
        isTrue,
      );
    });

    test('a category the filter empties goes, a fetched one stays', () {
      const fetched = RuleGroup(
        id: 'g2',
        name: 'List',
        source: RuleSource(
          url: 'https://lists.example/ru.txt',
          direction: RuleDirection.bypass,
        ),
      );
      final policy = TrafficPolicy(
        rules: [
          _rule('a.example', groupId: _work.id),
          address,
        ],
        groups: const [_work, fetched],
      );

      final names = policy.onlyRulesWhere((rule) => rule.kind.aboutAName);
      final addresses = policy.onlyRulesWhere((rule) => !rule.kind.aboutAName);

      expect(names.rules.single.value, 'a.example');
      expect(names.groups, [_work, fetched]);
      expect(addresses.rules, [address]);
      expect(addresses.groups, [fetched]);
    });

    test('only the rules without a category are filed under a new one', () {
      final policy = TrafficPolicy(
        rules: [
          _rule('a.example', groupId: _work.id),
          _rule('b.example'),
        ],
        groups: const [_work],
      );
      const imported = RuleGroup(id: 'g3', name: 'Import');

      final filed = policy.filedUnder(imported);

      expect(filed.groups, [_work, imported]);
      expect(filed.rules.map((rule) => rule.groupId), [_work.id, 'g3']);
      expect(
        TrafficPolicy(
          rules: [_rule('a.example', groupId: _work.id)],
          groups: const [_work],
        ).filedUnder(imported).groups,
        [_work],
        reason: 'a category with nothing to hold is not made',
      );
    });

    test('moved rules keep their places and change only the category', () {
      final policy = TrafficPolicy(
        rules: [
          _rule('a.example'),
          _rule('b.example', groupId: _work.id),
          _rule('c.example'),
        ],
        groups: const [_work],
      );

      final into = policy.withRulesMoved({policy.rules[0]}, _work.id);
      expect(into.rules.map((rule) => (rule.value, rule.groupId)), [
        ('a.example', _work.id),
        ('b.example', _work.id),
        ('c.example', null),
      ]);

      final out = into.withRulesMoved({into.rules[0], into.rules[1]}, null);
      expect(out.rules.map((rule) => rule.groupId), [null, null, null]);
    });

    test('a rule placed beside another takes its category and its spot', () {
      const home = RuleGroup(id: 'g2', name: 'Home');
      final policy = TrafficPolicy(
        rules: [
          _rule('a.example'),
          _rule('b.example', groupId: _work.id),
          _rule('c.example', groupId: _work.id),
        ],
        groups: const [_work, home],
      );

      final placed = policy.withRulesPlaced(
        [policy.rules[0]],
        policy.rules[2],
        after: false,
      );
      expect(placed.rules.map((rule) => (rule.value, rule.groupId)), [
        ('b.example', _work.id),
        ('a.example', _work.id),
        ('c.example', _work.id),
      ]);
      expect(policy.withGroupPlaced(home.id, _work.id, after: false).groups, [
        home,
        _work,
      ]);
    });

    test(
      'rules placed together keep their order and gather at a carried one',
      () {
        final policy = TrafficPolicy(
          rules: [
            _rule('a.example'),
            _rule('b.example', groupId: _work.id),
            _rule('c.example'),
            _rule('d.example', groupId: _work.id),
          ],
          groups: const [_work],
        );
        final [a, b, c, d] = policy.rules;

        final placed = policy.withRulesPlaced([c, a], d, after: true);
        expect(placed.rules.map((rule) => (rule.value, rule.groupId)), [
          ('b.example', _work.id),
          ('d.example', _work.id),
          ('a.example', _work.id),
          ('c.example', _work.id),
        ]);

        final gathered = policy.withRulesPlaced([b, d], b, after: false);
        expect(gathered.rules.map((rule) => rule.value), [
          'a.example',
          'b.example',
          'd.example',
          'c.example',
        ]);
      },
    );

    test('placed rules the policy has lost follow the ones it holds', () {
      final policy = TrafficPolicy(
        rules: [
          _rule('a.example'),
          _rule('b.example'),
          _rule('c.example'),
          _rule('d.example'),
        ],
      );
      final [a, b, c, d] = policy.rules;
      final lost = _rule('lost.example');
      List<String> placed(
        List<TrafficRule> rules,
        TrafficRule beside, {
        bool after = true,
      }) => [
        for (final rule
            in policy.withRulesPlaced(rules, beside, after: after).rules)
          rule.value,
      ];

      expect(placed([c, lost, a, lost], d), [
        'b.example',
        'd.example',
        'a.example',
        'c.example',
        'lost.example',
        'lost.example',
      ]);
      expect(placed([d, lost], b, after: false), [
        'a.example',
        'd.example',
        'lost.example',
        'b.example',
        'c.example',
      ]);
      expect(placed([a, b], lost), [
        for (final rule in policy.rules) rule.value,
      ], reason: 'the rule to stand beside is gone');
    });

    test('rules a move took go back to their place and category', () {
      final policy = TrafficPolicy(
        rules: [
          _rule('a.example'),
          _rule('b.example', groupId: _work.id),
          _rule('c.example'),
        ],
        groups: const [_work],
      );
      final [a, _, c] = policy.rules;
      final places = policy.placesOf(rules: [c, a]);

      final moved = policy
          .withRulesPlaced([c, a], policy.rules[1], after: true)
          .withRule(_rule('d.example'));
      final back = moved.withPlacesBack(places);

      expect(back.rules.map((rule) => (rule.value, rule.groupId)), [
        ('a.example', null),
        ('b.example', _work.id),
        ('c.example', null),
        ('d.example', null),
      ]);
    });

    test('deleted rules come back where they stood', () {
      final policy = TrafficPolicy(
        rules: [
          _rule('a.example'),
          _rule('b.example', groupId: _work.id),
          _rule('c.example'),
          _rule('d.example'),
        ],
        groups: const [_work],
      );
      final removed = [
        (index: 1, rule: policy.rules[1]),
        (index: 3, rule: policy.rules[3]),
      ];

      final emptied = policy.withoutRules({policy.rules[1], policy.rules[3]});
      expect(emptied.rules.map((rule) => rule.value), [
        'a.example',
        'c.example',
      ]);

      final back = emptied.withRulesPutBack(removed);
      expect(back.rules.map((rule) => rule.value), [
        'a.example',
        'b.example',
        'c.example',
        'd.example',
      ]);
      expect(back.rules[1].groupId, _work.id);

      final orphaned = emptied.withoutGroup(_work.id).withRulesPutBack(removed);
      expect(
        orphaned.rules.firstWhere((rule) => rule.value == 'b.example').groupId,
        isNull,
        reason: 'its category went meanwhile',
      );
    });

    test('a deleted selector comes back with what it led', () {
      const video = TrafficSelector(id: 'v', name: 'Video');
      const office = TrafficSelector(id: 'o', name: 'Office');
      final before = TrafficPolicy(
        rules: [
          _rule('a.example').copyWith(selectorId: 'v'),
          _rule('b.example').copyWith(selectorId: 'v'),
          _rule('c.example'),
        ],
        groups: [_work.copyWith(selectorId: 'v')],
        selectors: const [video, office],
      );

      final without = before.withoutSelector('v');
      final meanwhile = without.withRule(
        without.rules[1].copyWith(selectorId: 'o'),
      );
      final back = meanwhile.withSelectorPutBack((id: 'v', before: before));

      expect(back.selectors, [video, office]);
      expect(
        {for (final rule in back.rules) rule.value: rule.selectorId},
        {'a.example': 'v', 'b.example': 'o', 'c.example': null},
      );
      expect(back.groups.single.selectorId, 'v');
      expect(
        back.withSelectorPutBack((id: 'v', before: before)).selectors,
        hasLength(2),
        reason: 'one already here stays',
      );
    });

    test('deleted rules come back among the ones added meanwhile', () {
      final policy = TrafficPolicy(
        rules: [_rule('new.example'), _rule('c.example')],
      );

      final back = policy.withRulesPutBack([
        (index: 9, rule: _rule('last.example')),
        (index: 1, rule: _rule('first.example')),
        (
          index: 0,
          rule: _rule('c.example').copyWith(direction: RuleDirection.block),
        ),
        (index: 1, rule: _rule('second.example')),
        (index: 9, rule: _rule('very.last.example')),
        (index: 2, rule: _rule('first.example')),
      ]);

      expect(back.rules.map((rule) => rule.value), [
        'new.example',
        'second.example',
        'first.example',
        'c.example',
        'last.example',
        'very.last.example',
      ]);
      expect(back.rules[3].direction, policy.rules[1].direction);
    });
  });

  group('application groups', () {
    const bank = 'ru.example.bank';
    const shop = 'ru.example.shop';
    const browser = 'org.example.browser';
    const banks = AppGroup(id: 'a1', name: 'Banks');
    const shops = AppGroup(id: 'a2', name: 'Shops');

    final filed = TrafficPolicy(
      appsEnabled: true,
      appsMode: AppsMode.allExceptListed,
      appPackages: [bank, shop, browser],
      appGroups: [banks, shops],
      appGroupOf: {bank: 'a1', shop: 'a2'},
    );

    test('the apps of each group come in the order they were given', () {
      expect(filed.appsByGroup([shop, browser, bank]), {
        'a2': {shop},
        'a1': {bank},
      });
    });

    test('a group switched off leaves the list in force, not the choice', () {
      final off = filed.withAppGroup(banks.copyWith(enabled: false));

      expect(off.appPackages, [bank, shop, browser]);
      expect(off.activeAppPackages, [shop, browser]);
      expect(off.appsFor(onDesktop: false), [shop, browser]);
      expect(off.sendsAppThroughTunnel(bank, onDesktop: false), isTrue);
      expect(
        off.withAppGroup(banks.copyWith(enabled: true)).activeAppPackages,
        [bank, shop, browser],
      );
    });

    test('filing an app again moves it, and one no list holds leaves', () {
      final moved = filed.withAppsFiled({bank}, 'a2');
      expect(moved.appGroupOf, {bank: 'a2', shop: 'a2'});

      final unticked = moved.withAppPackages([shop, browser]);
      expect(unticked.withOnlyFiled(const {}).appGroupOf, {shop: 'a2'});
      expect(unticked.withOnlyFiled({bank}), same(unticked));
    });

    test('an app put into a group is chosen with it', () {
      const game = 'com.example.game';
      final chosen = filed.withAppsChosen({game, bank}, onDesktop: false);

      expect(chosen.appPackages, [bank, shop, browser, game]);
      expect(chosen.withAppsFiled({game}, 'a1').appGroupOf, {
        bank: 'a1',
        shop: 'a2',
        game: 'a1',
      });
      expect(filed.withAppsChosen({bank}, onDesktop: false), same(filed));
    });

    test('an app placed beside another takes its spot and its group', () {
      const game = 'com.example.game';
      final placed = filed.withAppsPlaced(
        [browser],
        bank,
        after: true,
        onDesktop: false,
      );
      expect(placed.appPackages, [bank, browser, shop]);
      expect(placed.appGroupOf, {bank: 'a1', browser: 'a1', shop: 'a2'});

      final chosen = filed.withAppsPlaced(
        [game],
        shop,
        after: false,
        onDesktop: false,
      );
      expect(chosen.appPackages, [bank, game, shop, browser]);
      expect(chosen.appGroupOf[game], 'a2');

      final out = filed.withAppsPlaced(
        [bank],
        browser,
        after: true,
        onDesktop: false,
      );
      expect(out.appPackages, [shop, browser, bank]);
      expect(out.appGroupOf, {shop: 'a2'});
    });

    test('apps placed together keep their order and join its group', () {
      const game = 'com.example.game';
      final placed = filed.withAppsPlaced(
        [game, browser],
        bank,
        after: false,
        onDesktop: false,
      );
      expect(placed.appPackages, [browser, game, bank, shop]);
      expect(placed.appGroupOf, {
        bank: 'a1',
        browser: 'a1',
        game: 'a1',
        shop: 'a2',
      });
    });

    test('apps and groups a move took go back where they stood', () {
      final apps = filed.placesOf(apps: [browser, bank], onDesktop: false);
      final moved = filed.withAppsPlaced(
        [browser, bank],
        shop,
        after: true,
        onDesktop: false,
      );
      final back = moved.withPlacesBack(apps);
      expect(back.appPackages, filed.appPackages);
      expect(back.appGroupOf, filed.appGroupOf);

      final groups = filed.placesOf(appGroups: ['a2']);
      final swapped = filed.withAppGroupPlaced('a2', 'a1', after: false);
      expect(swapped.withPlacesBack(groups).appGroups, filed.appGroups);
    });

    test('groups trade places', () {
      expect(filed.withAppGroupPlaced('a2', 'a1', after: false).appGroups, [
        shops,
        banks,
      ]);
      expect(filed.withAppGroupPlaced('a2', 'gone', after: false), same(filed));
    });

    test('a program moved by an update keeps its place and its group', () {
      const old = r'C:\App\1.0\app.exe';
      const moved = r'C:\App\2.0\app.exe';
      const other = r'C:\Tools\tool.exe';
      final policy = TrafficPolicy(appPaths: [old, other])
          .withAppGroup(banks)
          .withAppsFiled({old}, banks.id);

      final replaced = policy.withAppPathReplaced(old, moved);

      expect(replaced.appPaths, [moved, other]);
      expect(replaced.appGroupOf, {moved: banks.id});
      expect(policy.withAppPathReplaced(old, other).appPaths, [other]);
    });

    test('dissolving keeps the apps chosen, deleting takes them along', () {
      final dissolved = filed.withoutAppGroup('a1', withApps: false);
      expect(dissolved.appGroups, [shops]);
      expect(dissolved.appPackages, [bank, shop, browser]);
      expect(dissolved.appGroupOf, {shop: 'a2'});

      final deleted = filed.withoutAppGroup('a1', withApps: true);
      expect(deleted.appPackages, [shop, browser]);
      expect(deleted.appGroupOf, {shop: 'a2'});
    });

    test('a deleted group comes back where it stood, with its apps', () {
      final shopping = filed.withAppsFiled({browser}, 'a2');
      final deleted = shopping.withoutAppGroup('a2', withApps: true);

      final back = deleted.withAppGroupPutBack((id: 'a2', before: shopping));

      expect(back.appGroups, [banks, shops]);
      expect(back.appPackages, [bank, shop, browser]);
      expect(back.appGroupOf, shopping.appGroupOf);
      expect(
        filed.withoutAppGroup('a1', withApps: false).withAppGroupPutBack((
          id: 'a1',
          before: filed,
        )).appGroupOf,
        filed.appGroupOf,
      );
    });

    test('a group put back leaves what changed meanwhile', () {
      final deleted = filed
          .withoutAppGroup('a1', withApps: true)
          .withAppsFiled({browser}, 'a2')
          .withAppsPlaced([bank], shop, after: true, onDesktop: false);

      final back = deleted.withAppGroupPutBack((id: 'a1', before: filed));

      expect(back.appGroups, [banks, shops]);
      expect(back.appPackages, [shop, bank, browser]);
      expect(back.appGroupOf, {bank: 'a2', shop: 'a2', browser: 'a2'});
      expect(
        filed.withAppGroupPutBack((id: 'gone', before: filed)),
        same(filed),
      );
    });

    test('a bypassed app leaves a group that would hold it back', () {
      final off = filed.withAppGroup(banks.copyWith(enabled: false));

      final bypassed = off.withAppsBypassed({bank}, onDesktop: false);

      expect(bypassed.appGroupOf, {shop: 'a2'});
      expect(bypassed.activeAppPackages, contains(bank));
    });

    test('a merge joins groups by id and keeps the filing here', () {
      final incoming = TrafficPolicy(
        appPackages: [bank, 'ru.example.taxi'],
        appGroups: [
          AppGroup(id: 'a1', name: 'Money'),
          AppGroup(id: 'a3', name: 'Rides'),
        ],
        appGroupOf: {bank: 'a3', 'ru.example.taxi': 'a3'},
      );

      final merged = filed.mergedWith(incoming);

      expect(merged.appGroups.map((group) => group.name), [
        'Banks',
        'Shops',
        'Rides',
      ]);
      expect(merged.appGroupOf[bank], 'a1');
      expect(merged.appGroupOf['ru.example.taxi'], 'a3');
    });
  });

  group('apps blocked outright', () {
    const game = 'com.example.game';
    const bank = 'ru.example.bank';
    const games = AppGroup(id: 'a1', name: 'Games');

    test('blocking takes an app off the split list, choosing it there '
        'unblocks it', () {
      final policy = TrafficPolicy(
        appsEnabled: true,
        appPackages: [game, bank],
      );

      final blocked = policy.withBlockedAppPackages([game]);
      expect(blocked.blockedAppPackages, [game]);
      expect(blocked.appPackages, [bank]);

      final chosen = blocked.withAppPackages([bank, game]);
      expect(chosen.blockedAppPackages, isEmpty);
      expect(chosen.appPackages, [bank, game]);
    });

    test('a program is told apart from its spelling on Windows', () {
      final policy = TrafficPolicy(appPaths: [r'C:\Games\Game.exe']);

      final blocked = policy.withBlockedAppPaths([r'c:\games\game.exe']);

      expect(blocked.appPaths, isEmpty);
      expect(
        blocked.blockedApp(r'C:\GAMES\GAME.EXE', onDesktop: true),
        r'c:\games\game.exe',
      );
    });

    test('a blocked app goes nowhere, whatever the split says', () {
      final policy = TrafficPolicy().withBlockedAppPackages([game]);

      expect(policy.sendsAppThroughTunnel(game, onDesktop: false), isFalse);
      expect(policy.sendsAppThroughTunnel(bank, onDesktop: false), isTrue);
    });

    test(
      'a desktop path is routed whatever its case, a package only exactly',
      () {
        final policy = TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.onlyListed,
          appPaths: [r'C:\Apps\Chat.exe'],
          blockedAppPaths: [r'C:\Games\Game.exe'],
          appPackages: [bank],
        );

        final desktop = policy.appRouting(onDesktop: true);
        expect(desktop.sendsThroughTunnel(r'c:\apps\chat.EXE'), isTrue);
        expect(desktop.sendsThroughTunnel(r'C:\Apps\other.exe'), isFalse);
        expect(
          policy
              .copyWith(appsMode: AppsMode.allExceptListed)
              .appRouting(onDesktop: true)
              .sendsThroughTunnel(r'C:\GAMES\game.exe'),
          isFalse,
        );

        final android = policy.appRouting(onDesktop: false);
        expect(android.sendsThroughTunnel(bank), isTrue);
        expect(android.sendsThroughTunnel(bank.toUpperCase()), isFalse);
      },
    );

    test(
      'a group holds a blocked app, and switched off it lifts the block',
      () {
        final filed = TrafficPolicy(appGroups: [games])
            .withBlockedAppPackages([game])
            .withAppsFiled({game}, games.id);
        expect(filed.appGroupOf, {game: games.id});

        final off = filed.withAppGroup(games.copyWith(enabled: false));
        expect(off.blockedAppPackages, [game]);
        expect(off.blockedAppsFor(onDesktop: false), isEmpty);
        expect(off.sendsAppThroughTunnel(game, onDesktop: false), isTrue);
      },
    );

    test(
      'filing a blocked app into a group does not choose it for the split',
      () {
        final blocked = TrafficPolicy(appGroups: [games])
            .withBlockedAppPackages([game]);

        expect(blocked.withAppsChosen({game}, onDesktop: false), same(blocked));
      },
    );

    test('deleting a group with its apps unblocks them', () {
      final filed = TrafficPolicy(appGroups: [games])
          .withBlockedAppPackages([game])
          .withAppsFiled({game}, games.id);

      final deleted = filed.withoutAppGroup(games.id, withApps: true);

      expect(deleted.blockedAppPackages, isEmpty);
      expect(deleted.appGroupOf, isEmpty);
    });

    test('a deleted group blocks its apps again, on their networks', () {
      final filed = TrafficPolicy(appGroups: [games])
          .withBlockedAppPackages([bank, game])
          .withBlockedAppNetwork(game, AppBlockNetwork.cellular)
          .withAppsFiled({game}, games.id);

      final back = filed
          .withoutAppGroup(games.id, withApps: true)
          .withAppGroupPutBack((id: games.id, before: filed));

      expect(back.blockedAppPackages, [bank, game]);
      expect(back.blockedAppNetworks, {game: AppBlockNetwork.cellular});
      expect(back.appPackages, isEmpty);
      expect(back.appGroupOf, {game: games.id});
    });

    test('a network is kept for a blocked app alone, and goes with the '
        'block', () {
      final blocked = TrafficPolicy()
          .withBlockedAppPackages([game])
          .withBlockedAppNetwork(game, AppBlockNetwork.cellular);
      expect(blocked.blockedAppNetworks, {game: AppBlockNetwork.cellular});
      expect(
        blocked.withBlockedAppNetwork(bank, AppBlockNetwork.wifi),
        same(blocked),
      );
      expect(
        blocked.withBlockedAppNetwork(game, null).blockedAppNetworks,
        isEmpty,
      );

      expect(blocked.withBlockedAppPackages([]).blockedAppNetworks, isEmpty);
      expect(blocked.withAppPackages([game]).blockedAppNetworks, isEmpty);
    });

    test('a pause is kept for a blocked app alone, drops those over, and '
        'goes with the block', () {
      final now = DateTime.utc(2026, 11, 15, 12);
      final blocked = TrafficPolicy()
          .withBlockedAppPackages([game, bank])
          .withBlockedAppPaused(
            bank,
            now.subtract(const Duration(minutes: 1)),
            now: now.subtract(const Duration(minutes: 20)),
          )
          .withBlockedAppPaused(
            game,
            now.add(const Duration(minutes: 15)),
            now: now,
          );
      expect(blocked.blockedAppPauses, {
        game: now.add(const Duration(minutes: 15)),
      });
      expect(
        blocked.withBlockedAppPaused('org.example.other', now, now: now),
        same(blocked),
      );
      expect(
        blocked.withBlockedAppPaused(game, null, now: now).blockedAppPauses,
        isEmpty,
      );
      expect(blocked.withBlockedAppPackages([bank]).blockedAppPauses, isEmpty);
    });

    test('a pause from the notification is taken for a blocked app unless a '
        'later one is there', () {
      final now = DateTime.utc(2026, 11, 15, 12);
      final soon = now.add(const Duration(minutes: 15));
      final blocked = TrafficPolicy().withBlockedAppPackages([game, bank]);

      final taken = blocked.withBlockedAppsLetThrough({
        game: soon,
        bank: now.subtract(const Duration(minutes: 1)),
        'org.example.other': soon,
      }, now: now);
      expect(taken.blockedAppPauses, {game: soon});

      final later = blocked.withBlockedAppPaused(
        game,
        soon.add(_hour),
        now: now,
      );
      expect(
        later.withBlockedAppsLetThrough({game: soon}, now: now),
        same(later),
      );
    });

    test('switching new apps on counts from now, and off forgets the marks '
        'but keeps the block', () {
      final now = DateTime.utc(2026, 11, 15, 12);
      final on = TrafficPolicy().withNewAppsBlocked(blocked: true, now: now);
      expect(on.blockNewAppsSince, now);
      expect(
        on.withNewAppsBlocked(blocked: true, now: now.add(_hour)),
        same(on),
      );

      final taken = on.withNewAppsTaken({game: now.add(_hour)});
      final off = taken.withNewAppsBlocked(blocked: false, now: now);
      expect(off.blockNewAppsSince, isNull);
      expect(off.newlyBlockedApps, isEmpty);
      expect(off.blockedAppPackages, [game]);
    });

    test('an app installed after the moment is blocked and marked, and the '
        'moment moves past it', () {
      final now = DateTime.utc(2026, 11, 15, 12);
      final on = TrafficPolicy(appPackages: [bank])
          .withNewAppsBlocked(blocked: true, now: now);

      final taken = on.withNewAppsTaken({
        game: now.add(_hour),
        bank: now.add(_hour * 2),
        'org.example.old': now.subtract(_hour),
      });

      expect(taken.blockedAppPackages, [game]);
      expect(taken.newlyBlockedApps, [game]);
      expect(taken.appPackages, [bank]);
      expect(taken.blockNewAppsSince, now.add(_hour * 2));
      expect(taken.withNewAppsTaken({game: now.add(_hour)}), same(taken));
      final off = TrafficPolicy();
      expect(off.withNewAppsTaken({game: now}), same(off));
      expect(
        on.withNewAppsTaken({'org.example.old': now.subtract(_hour)}),
        same(on),
      );
    });

    test('an app unblocked by hand is not taken again', () {
      final now = DateTime.utc(2026, 11, 15, 12);
      final taken = TrafficPolicy()
          .withNewAppsBlocked(blocked: true, now: now)
          .withNewAppsTaken({game: now.add(_hour)});

      final unblocked = taken.withBlockedAppPackages([]);

      expect(unblocked.newlyBlockedApps, isEmpty);
      expect(
        unblocked.withNewAppsTaken({game: now.add(_hour)}).blockedAppPackages,
        isEmpty,
      );
    });

    test('under an «only these» list a new app only moves the moment', () {
      final now = DateTime.utc(2026, 11, 15, 12);
      final on = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: [bank],
      ).withNewAppsBlocked(blocked: true, now: now);

      final taken = on.withNewAppsTaken({game: now.add(_hour)});

      expect(taken.blockedAppPackages, isEmpty);
      expect(taken.blockNewAppsSince, now.add(_hour));
    });

    test('a pause or a network chosen for a new app takes its mark off', () {
      final now = DateTime.utc(2026, 11, 15, 12);
      final taken = TrafficPolicy()
          .withNewAppsBlocked(blocked: true, now: now)
          .withNewAppsTaken({game: now.add(_hour), bank: now.add(_hour)});

      expect(
        taken
            .withBlockedAppNetwork(game, AppBlockNetwork.wifi)
            .newlyBlockedApps,
        [bank],
      );
      expect(
        taken
            .withBlockedAppPaused(bank, now.add(_hour), now: now)
            .newlyBlockedApps,
        [game],
      );
    });

    test(
      'a merge takes a rule once, and the first one here or there stays',
      () {
        final quic = FlowCondition.of(
          network: RuleNetwork.udp,
          ports: const [PortRange(443, 443)],
        );
        TrafficRule named(
          String value,
          RuleDirection direction, {
          String? groupId,
          FlowCondition? flow,
        }) => TrafficRule(
          kind: RuleKind.zone,
          value: value,
          direction: direction,
          groupId: groupId,
          flow: flow,
        );
        final here = TrafficPolicy(
          rules: [
            named('a.example', RuleDirection.tunnel, groupId: _work.id),
            _rule('b.example', enabled: false),
          ],
          groups: const [_work],
        );
        final incoming = TrafficPolicy(
          rules: [
            named('c.example', RuleDirection.block),
            named('a.example', RuleDirection.bypass),
            named('a.example', RuleDirection.block, flow: quic),
            _rule('b.example'),
            named('c.example', RuleDirection.tunnel, groupId: 'other'),
          ],
        );

        final merged = here.mergedWith(incoming);

        expect(
          merged.rules.map(
            (rule) => (rule.value, rule.direction, rule.groupId, rule.enabled),
          ),
          [
            ('a.example', RuleDirection.tunnel, _work.id, true),
            ('b.example', RuleDirection.tunnel, null, false),
            ('c.example', RuleDirection.block, null, true),
            ('a.example', RuleDirection.block, null, true),
          ],
        );
        expect(merged.mergedWith(incoming).rules, merged.rules);
      },
    );

    test('a merge blocks what either side blocks, and the block wins', () {
      final here = TrafficPolicy(appPackages: [game, bank]);
      final incoming = TrafficPolicy(blockedAppPackages: [game]);

      final merged = here.mergedWith(incoming);

      expect(merged.blockedAppPackages, [game]);
      expect(merged.appPackages, [bank]);
    });
  });

  group('the device and the session', () {
    test('the session of another policy brings no leak protection along', () {
      final here = TrafficPolicy(
        killSwitch: KillSwitchMode.strict,
        allowedDnsServers: const ['10.0.0.53'],
        blockedAppPackages: const ['com.example.game'],
        appGroups: const [AppGroup(id: 'a1', name: 'Games')],
        appGroupOf: const {'com.example.game': 'a1'},
        extraLocalNetworks: const ['100.64.5.0/24'],
        invisibleOnLan: true,
        primaryDns: '1.1.1.1',
      );
      final there = TrafficPolicy(
        rulesEnabled: true,
        rules: [_rule('there.example')],
        domainStrategy: DomainStrategy.ipIfNonMatch,
        appsEnabled: true,
        appPackages: const ['com.example.bank'],
        primaryDns: '9.9.9.9',
        tunnelOnlyDns: true,
      );

      final joined = TrafficPolicy.of(
        device: here.device,
        session: there.session,
      );

      expect(joined.killSwitch, KillSwitchMode.strict);
      expect(joined.allowedDnsServers, ['10.0.0.53']);
      expect(joined.blockedAppPackages, ['com.example.game']);
      expect(joined.appGroupOf, {'com.example.game': 'a1'});
      expect(joined.extraLocalNetworks, ['100.64.5.0/24']);
      expect(joined.invisibleOnLan, isTrue);
      expect(joined.rules.single.value, 'there.example');
      expect(joined.domainStrategy, DomainStrategy.ipIfNonMatch);
      expect(joined.appPackages, ['com.example.bank']);
      expect(joined.primaryDns, '9.9.9.9');
      expect(joined.tunnelOnlyDns, isTrue);
    });
  });
}
