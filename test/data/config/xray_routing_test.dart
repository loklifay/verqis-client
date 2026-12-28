import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/tunnel/chain_bridge.dart';
import 'package:verqis_client/core/ip/local_networks.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/xray_dpi.dart';
import 'package:verqis_client/data/config/xray_routing.dart';
import 'package:verqis_client/data/config/xray_selectors.dart';
import 'package:verqis_client/data/config/xray_support.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/domain/traffic/traffic_selector.dart';
import 'package:flutter_test/flutter_test.dart';

const String _endpoint = '203.0.113.10';

Map<String, Object?> _document() => <String, Object?>{
  'inbounds': <Object?>[
    <String, Object?>{'port': 10808, 'protocol': 'socks'},
  ],
  'outbounds': <Object?>[
    <String, Object?>{'protocol': 'vless', 'settings': <String, Object?>{}},
  ],
};

TrafficRule _rule(RuleKind kind, String value, RuleDirection direction) =>
    TrafficRule(kind: kind, value: value, direction: direction);

List<Map<String, Object?>> _rulesOf(Map<String, Object?> document) =>
    readObjectList(readObject(document, 'routing'), 'rules');

List<Map<String, Object?>> _outboundsOf(Map<String, Object?> document) =>
    readObjectList(document, 'outbounds');

/// Another address and transport, so a test can tell what came from where.
Map<String, Object?> _exitDocument() => <String, Object?>{
  'inbounds': <Object?>[
    <String, Object?>{'port': 10808, 'protocol': 'socks'},
  ],
  'outbounds': <Object?>[
    <String, Object?>{
      'protocol': 'vless',
      'settings': <String, Object?>{'address': '198.51.100.7', 'port': 443},
      'streamSettings': <String, Object?>{'security': 'reality'},
    },
  ],
};

Map<String, Object?> _entryDocument() => <String, Object?>{
  ..._document(),
  'outbounds': <Object?>[
    <String, Object?>{
      'protocol': 'vless',
      'settings': <String, Object?>{'address': _endpoint, 'port': 443},
    },
  ],
};

/// Whether the core would take [asked] by a name rule.
bool _takes(Map<String, Object?> rule, Map<String, Object?> asked) {
  final name = asked['name']! as String;
  final port = asked['port']! as int;
  final network = readString(rule, 'network');
  final ports = readString(rule, 'port');
  return readStringList(rule, 'domain').any(
        (match) => switch (match.split(':')) {
          ['full', final value] => name == value,
          ['domain', final value] => name == value || name.endsWith('.$value'),
          ['regexp', ...] => RegExp(match.split('(?i)').last).hasMatch(name),
          _ => false,
        },
      ) &&
      (network == null || network == asked['network']) &&
      (ports == null ||
          parseRulePorts(ports).ranges
              .any((range) => range.from <= port && port <= range.to));
}

void main() {
  group('the rules a policy becomes', () {
    test('a policy that is off leaves the document alone', () {
      final document = applyPolicyToXrayDocument(_document(), TrafficPolicy());

      expect(_rulesOf(document), isEmpty);
      expect(readObjectList(document, 'outbounds'), hasLength(1));
    });

    test('nothing about the server is written, so the app reaches it through '
        'the tunnel', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass)],
        ),
        bypassLocalNetwork: true,
      );

      final written = _rulesOf(document).expand(
        (rule) => [
          ...readStringList(rule, 'ip'),
          ...readStringList(rule, 'domain'),
        ],
      );
      expect(written, isNot(contains('$_endpoint/32')));
      expect(written.where((value) => value.contains(_endpoint)), isEmpty);
    });

    /// Case folding is added as the core's inline flag.
    test('a pattern goes to the core as its own matcher, case-folded', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _rule(
              RuleKind.regex,
              r'^.+\.googlevideo\.com$',
              RuleDirection.bypass,
            ),
          ],
        ),
      );

      final bypass = _rulesOf(document)
          .where((rule) => rule['outboundTag'] == XrayTags.direct)
          .toList();
      expect(
        bypass.firstWhere((rule) => rule.containsKey('domain'))['domain'],
        [r'regexp:(?i)^.+\.googlevideo\.com$'],
      );
    });

    test('a name, a zone and the two sets each get their own matcher', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _rule(RuleKind.domain, 'example.ru', RuleDirection.bypass),
            _rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass),
            _rule(RuleKind.geosite, 'category-ads-all', RuleDirection.block),
            _rule(RuleKind.geoip, 'ru', RuleDirection.bypass),
            _rule(RuleKind.ip, '198.51.100.0/24', RuleDirection.tunnel),
          ],
        ),
      );

      final rules = _rulesOf(document);
      expect(
        rules.firstWhere((rule) => rule['outboundTag'] == XrayTags.proxy)['ip'],
        ['198.51.100.0/24'],
      );
      final bypass = rules
          .where((rule) => rule['outboundTag'] == XrayTags.direct)
          .toList();
      expect(
        [
          for (final rule in bypass)
            if (rule['domain'] case final List<Object?> domains) ...domains,
        ],
        ['full:example.ru', 'domain:xn--p1ai'],
      );
      expect(bypass.last['ip'], ['geoip:ru']);
      expect(
        rules.firstWhere(
          (rule) => rule['outboundTag'] == XrayTags.block,
        )['domain'],
        ['geosite:category-ads-all'],
      );
    });

    test("a set of a provider's own table names its file", () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _rule(
              RuleKind.geoip,
              'ru',
              RuleDirection.bypass,
            ).copyWith(table: 'a' * 64),
            _rule(
              RuleKind.geosite,
              'google',
              RuleDirection.block,
            ).copyWith(table: 'b' * 64),
          ],
        ),
      );

      final rules = _rulesOf(document);
      expect(
        rules.firstWhere(
          (rule) => rule['outboundTag'] == XrayTags.direct,
        )['ip'],
        ['ext:../geo-provider/geoip-${'a' * 64}.dat:ru'],
      );
      expect(
        rules.firstWhere(
          (rule) => rule['outboundTag'] == XrayTags.block,
        )['domain'],
        ['ext:../geo-provider/geosite-${'b' * 64}.dat:google'],
      );
    });

    // The core takes the first matching rule, so specificity is spelt as order.
    test('the most specific rule is asked first, whatever its direction', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _rule(RuleKind.zone, 'ru', RuleDirection.tunnel),
            _rule(RuleKind.ip, '198.51.100.0/24', RuleDirection.tunnel),
            _rule(RuleKind.zone, 'example.ru', RuleDirection.bypass),
            _rule(RuleKind.ip, '198.51.100.7/32', RuleDirection.block),
            _rule(RuleKind.domain, 'ads.example.ru', RuleDirection.block),
          ],
        ),
      );

      expect(
        [
          for (final rule in _rulesOf(document))
            [rule['domain'] ?? rule['ip'], rule['outboundTag']],
        ],
        [
          [
            ['full:ads.example.ru'],
            XrayTags.block,
          ],
          [
            ['domain:example.ru'],
            XrayTags.direct,
          ],
          [
            ['domain:ru'],
            XrayTags.proxy,
          ],
          [
            ['198.51.100.7/32'],
            XrayTags.block,
          ],
          [
            ['198.51.100.0/24'],
            XrayTags.proxy,
          ],
        ],
      );
    });

    test(
      'a condition goes with its rule, ahead of the same value without one',
      () {
        final document = applyPolicyToXrayDocument(
          _document(),
          TrafficPolicy(
            rulesEnabled: true,
            rules: [
              _rule(RuleKind.zone, 'ru', RuleDirection.bypass),
              _rule(RuleKind.zone, 'youtube.com', RuleDirection.tunnel),
              TrafficRule(
                kind: RuleKind.zone,
                value: 'youtube.com',
                direction: RuleDirection.block,
                flow: FlowCondition.of(
                  network: RuleNetwork.udp,
                  ports: parseRulePorts('443').ranges,
                ),
              ),
              TrafficRule(
                kind: RuleKind.zone,
                value: 'ru',
                direction: RuleDirection.block,
                flow: FlowCondition.of(
                  ports: parseRulePorts('6881-6889').ranges,
                ),
              ),
            ],
          ),
        );

        expect(
          [
            for (final rule in _rulesOf(document))
              [
                rule['domain'],
                rule['network'],
                rule['port'],
                rule['outboundTag'],
              ],
          ],
          [
            [
              ['domain:youtube.com'],
              'udp',
              '443',
              XrayTags.block,
            ],
            [
              ['domain:youtube.com'],
              null,
              null,
              XrayTags.proxy,
            ],
            [
              ['domain:ru'],
              null,
              '6881-6889',
              XrayTags.block,
            ],
            [
              ['domain:ru'],
              null,
              null,
              XrayTags.direct,
            ],
          ],
        );
      },
    );

    /// The cases the Android classifier and the desktop service are held to.
    test('a flow goes as the engines send it', () {
      final shared = File('test/data/traffic/flow_rule_cases.json');
      final cases = readObjectList(
        decodeJsonObject(shared.readAsStringSync())!,
        'cases',
      );
      expect(cases, isNotEmpty);
      for (final entry in cases) {
        final rules = [
          for (final rule in readObjectList(entry, 'rules'))
            TrafficRule(
              kind: RuleKind.values.byName(rule['kind']! as String),
              value: rule['value']! as String,
              direction: RuleDirection.values.byName(
                rule['direction']! as String,
              ),
              flow: FlowCondition.of(
                network: enumNamed(
                  RuleNetwork.values,
                  readString(rule, 'network'),
                ),
                ports: parseRulePorts(readString(rule, 'ports') ?? '').ranges,
              ),
            ),
        ];
        final document = applyPolicyToXrayDocument(
          _document(),
          TrafficPolicy(rulesEnabled: true, rules: rules),
        );

        for (final asked in readObjectList(entry, 'asked')) {
          final decides = asked['decides']! as int;
          final direction = decides < 0 ? null : rules[decides].direction;
          final matched = _rulesOf(document)
              .where((rule) => _takes(rule, asked))
              .firstOrNull;
          expect(
            XrayRuleTag.parse('${matched?['ruleTag']}')?.direction,
            direction,
            reason: '${entry['about']}: $asked',
          );
        }
      }
    });

    test('conditions shared by many names take one rule each', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            for (var name = 0; name < 50; name++)
              for (final network in RuleNetwork.values)
                TrafficRule(
                  kind: RuleKind.domain,
                  value: 'site$name.example',
                  direction: RuleDirection.block,
                  flow: FlowCondition.of(network: network),
                ),
          ],
        ),
      );

      expect(_rulesOf(document), hasLength(2));
    });

    test('each tier of a list follows the hand-written rules of that tier', () {
      final first = 'a' * 64;
      final second = 'b' * 64;
      String tier(String table, String code) =>
          'ext:../geo-provider/geosite-$table.dat:$code';
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          groups: [
            RuleGroup(
              id: 'g1',
              name: 'Lists',
              source: RuleSource(
                url: 'https://example.org/list.txt',
                direction: RuleDirection.bypass,
                lists: [
                  RuleListFile(digest: first, names: 2, zones: {2: 1, 4: 3}),
                  RuleListFile(digest: second, names: 0, zones: {2: 5}),
                ],
              ),
            ),
          ],
          rules: [
            _rule(RuleKind.zone, 'example.ru', RuleDirection.tunnel),
            _rule(RuleKind.domain, 'ads.example.ru', RuleDirection.block),
            _rule(
              RuleKind.list,
              first,
              RuleDirection.bypass,
            ).copyWith(table: 'c' * 64),
            _rule(
              RuleKind.list,
              second,
              RuleDirection.block,
            ).copyWith(table: 'd' * 64),
            _rule(RuleKind.regex, '^ads', RuleDirection.block),
          ],
        ),
      );

      final rules = _rulesOf(document);
      expect(
        [
          for (final rule in rules) [rule['domain'], rule['outboundTag']],
        ],
        [
          [
            ['full:ads.example.ru'],
            XrayTags.block,
          ],
          [
            [tier('c' * 64, 'names')],
            XrayTags.direct,
          ],
          [
            [tier('c' * 64, 'zones-4')],
            XrayTags.direct,
          ],
          [
            ['domain:example.ru'],
            XrayTags.proxy,
          ],
          [
            [tier('c' * 64, 'zones-2')],
            XrayTags.direct,
          ],
          [
            [tier('d' * 64, 'zones-2')],
            XrayTags.block,
          ],
          [
            [r'regexp:(?i)^ads'],
            XrayTags.block,
          ],
        ],
      );
      final tags = [for (final rule in rules) readString(rule, 'ruleTag')];
      expect(tags.toSet(), hasLength(tags.length));
      expect(
        XrayRuleTag.parse(tags[1] ?? ''),
        XrayRuleTag('list', direction: RuleDirection.bypass, value: first),
      );
    });

    test('a list without its table or its tiers is not written', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.list, 'a' * 64, RuleDirection.bypass)],
        ),
      );

      expect(_rulesOf(document), isEmpty);
    });

    test('a value written twice keeps the direction it was first given', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _rule(RuleKind.domain, 'example.ru', RuleDirection.bypass),
            _rule(RuleKind.domain, 'example.ru', RuleDirection.tunnel),
          ],
        ),
      );

      final rules = _rulesOf(document);
      expect(rules, hasLength(1));
      expect(rules.single['outboundTag'], XrayTags.direct);
    });

    test('patterns keep the order they were written in', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _rule(RuleKind.regex, '^a', RuleDirection.bypass),
            _rule(RuleKind.regex, '^b', RuleDirection.tunnel),
            _rule(RuleKind.regex, '^c', RuleDirection.bypass),
          ],
        ),
      );

      expect(
        [for (final rule in _rulesOf(document)) rule['outboundTag']],
        [XrayTags.direct, XrayTags.proxy, XrayTags.direct],
      );
    });

    test('every rule carries a tag that reads back as where it came from', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [
            _rule(RuleKind.zone, 'ru', RuleDirection.tunnel),
            _rule(RuleKind.geoip, 'ir', RuleDirection.block),
          ],
        ),
        bypassLocalNetwork: true,
      );

      expect(
        [
          for (final rule in _rulesOf(document))
            XrayRuleTag.parse(readString(rule, 'ruleTag') ?? ''),
        ],
        [
          const XrayRuleTag(XrayRuleTag.localNetwork),
          const XrayRuleTag('zone', direction: RuleDirection.tunnel),
          const XrayRuleTag(
            'geoip',
            direction: RuleDirection.block,
            value: 'ir',
          ),
          const XrayRuleTag(
            XrayRuleTag.byDefault,
            direction: RuleDirection.bypass,
          ),
        ],
      );
    });

    // The core refuses to start on a document that repeats a rule tag.
    test('no two rules share a tag, and each still reads back', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _rule(RuleKind.zone, 'example.ru', RuleDirection.bypassDpi),
            _rule(RuleKind.zone, 'cdn.example.ru', RuleDirection.bypassDpi),
            _rule(RuleKind.ip, '198.51.100.0/24', RuleDirection.bypass),
            _rule(RuleKind.ip, '198.51.100.7/32', RuleDirection.bypass),
            _rule(RuleKind.regex, '^a', RuleDirection.bypass),
            _rule(RuleKind.regex, '^b', RuleDirection.tunnel),
            _rule(RuleKind.regex, '^c', RuleDirection.bypass),
          ],
        ),
        dpiStrategy: const DpiStrategy(
          tls: DpiStream(split: ['1']),
          blockQuic: true,
        ),
      );

      final tags = [
        for (final rule in _rulesOf(document)) readString(rule, 'ruleTag'),
      ];
      expect(tags.toSet(), hasLength(tags.length));
      expect(
        {for (final tag in tags) XrayRuleTag.parse(tag ?? '')},
        {
          const XrayRuleTag('zone', direction: RuleDirection.bypassDpi),
          const XrayRuleTag('ip', direction: RuleDirection.bypass),
          const XrayRuleTag('regex', direction: RuleDirection.bypass),
          const XrayRuleTag('regex', direction: RuleDirection.tunnel),
        },
      );
    });

    test('a policy that lets everything past ends with a rule saying so', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_rule(RuleKind.zone, 'xn--p1ai', RuleDirection.tunnel)],
        ),
      );

      final last = _rulesOf(document).last;
      expect(last['network'], 'tcp,udp');
      expect(last['outboundTag'], XrayTags.direct);
    });
  });

  group('the local network', () {
    test('leaves the tunnel by a rule of its own', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(),
        bypassLocalNetwork: true,
      );

      final rules = _rulesOf(document);
      expect(rules, hasLength(1));
      expect(rules.last['ip'], localNetworkPrefixes);
      expect(rules.last['outboundTag'], XrayTags.direct);
    });

    test('narrowed to the connected subnets gets a rule the core knows by '
        'its tag', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(localNetworksConnectedOnly: true),
        bypassLocalNetwork: true,
      );

      final rules = _rulesOf(document);
      expect(rules, hasLength(2));
      expect(rules[0]['ip'], isNot(contains('10.0.0.0/8')));
      expect(rules[1]['ip'], connectedOnlyPrefixes);
      expect(rules[1]['outboundTag'], XrayTags.direct);
      expect(rules[1]['ruleTag'], 'amnezia:local:bypass:connected');
      expect(
        XrayRuleTag.parse(readString(rules[1], 'ruleTag') ?? '')?.origin,
        XrayRuleTag.localNetwork,
      );
    });

    test('a network behind a gateway is matched only where the platform '
        'says it is reachable', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          localNetworkRoutes: [
            LocalNetworkRoute(network: '10.50.0.0/16', gateway: '192.168.10.1'),
          ],
        ),
        bypassLocalNetwork: true,
      );

      final rules = _rulesOf(document);
      expect(rules[0]['ip'], isNot(contains('10.50.0.0/16')));
      expect(rules[1]['ip'], ['10.50.0.0/16']);
      expect(rules[1]['ruleTag'], 'amnezia:local:bypass:connected');
    });

    test('is matched before any rule that disagrees with it', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.ip, '192.168.0.0/16', RuleDirection.tunnel)],
        ),
        bypassLocalNetwork: true,
      );

      final rules = _rulesOf(document);
      expect(rules[0]['ip'], localNetworkPrefixes);
      expect(rules[0]['outboundTag'], XrayTags.direct);
      expect(rules[1]['outboundTag'], XrayTags.proxy);
    });

    test('switched off it adds nothing', () {
      final document = applyPolicyToXrayDocument(_document(), TrafficPolicy());

      expect(_rulesOf(document), isEmpty);
    });

    // AmneziaDNS sits inside the `172.16.0.0/12` the bypass names.
    test('keeps a private resolver of the session in the tunnel', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(),
        bypassLocalNetwork: true,
        resolvers: const ['172.29.172.254', '1.1.1.1'],
        heldInTunnel: const ['172.29.172.254'],
      );

      final rules = _rulesOf(document)
          .where((rule) => rule['outboundTag'] != XrayTags.block)
          .toList();
      expect(rules[0]['ip'], <String>['172.29.172.254/32']);
      expect(rules[0]['outboundTag'], XrayTags.proxy);
      expect(rules[1]['ip'], localNetworkPrefixes);
      expect(rules[1]['outboundTag'], XrayTags.direct);
    });

    test('keeps the server answering its rule set in the tunnel', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(),
        bypassLocalNetwork: true,
        resolvers: const ['1.1.1.1'],
        heldInTunnel: const ['172.29.172.254'],
      );

      final rules = _rulesOf(document);
      expect(rules[0]['ip'], <String>['172.29.172.254/32']);
      expect(rules[0]['outboundTag'], XrayTags.proxy);
    });

    test('keeps it in the tunnel where the default leaves it', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
        ),
        resolvers: const ['172.29.172.254', '1.1.1.1'],
        heldInTunnel: const ['172.29.172.254'],
      );

      final rules = _rulesOf(document)
          .where((rule) => rule['outboundTag'] != XrayTags.block)
          .toList();
      expect(rules[0]['ip'], <String>['172.29.172.254/32']);
      expect(rules[0]['outboundTag'], XrayTags.proxy);
      expect(rules.last['outboundTag'], XrayTags.direct);
    });

    // Android moves every name to the resolver it can ask over TLS.
    test('refuses a public resolver beside a private one encrypted', () {
      List<Map<String, Object?>> refusedOf(
        List<String> resolvers, {
        bool onDesktop = false,
      }) => _rulesOf(
        applyPolicyToXrayDocument(
          _document(),
          TrafficPolicy(),
          bypassLocalNetwork: true,
          resolvers: resolvers,
          onDesktop: onDesktop,
        ),
      ).takeWhile((rule) => rule['outboundTag'] == XrayTags.block).toList();

      final refused = refusedOf(const ['172.29.172.254', '1.1.1.1']);
      expect(refused.map((rule) => rule['ip']), [
        ['1.1.1.1'],
        ['1.1.1.1'],
      ]);
      expect(refused.map((rule) => (rule['network'], rule['port'])), [
        ('tcp,udp', 853),
        ('udp', 443),
      ]);
      expect(refusedOf(const ['1.1.1.1', '8.8.8.8']), isEmpty);
      expect(refusedOf(const ['172.29.172.254']), isEmpty);
      expect(
        refusedOf(const ['172.29.172.254', '1.1.1.1'], onDesktop: true),
        isEmpty,
      );
    });

    test('leaves a resolver of the home network to the bypass', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(),
        bypassLocalNetwork: true,
        resolvers: const ['192.168.1.2'],
      );

      final rules = _rulesOf(document);
      expect(rules, hasLength(1));
      expect(rules.last['ip'], localNetworkPrefixes);
    });

    test('says nothing about a public resolver', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(),
        bypassLocalNetwork: true,
        resolvers: const ['1.1.1.1', '8.8.8.8'],
      );

      final rules = _rulesOf(document);
      expect(rules, hasLength(1));
      expect(rules.last['ip'], localNetworkPrefixes);
    });
  });

  group('what the rules need to exist', () {
    test('the outbounds they point at are added once', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass)],
        ),
      );

      final outbounds = readObjectList(document, 'outbounds');
      expect(outbounds.first['tag'], XrayTags.proxy);
      expect(
        outbounds.map((outbound) => outbound['tag']),
        containsAll(<String>[XrayTags.direct, XrayTags.block]),
      );
    });

    test('sniffing is what gives a rule a name to match on', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass)],
        ),
      );

      final sniffing = readObject(
        readObjectList(document, 'inbounds').first,
        'sniffing',
      );
      expect(sniffing['enabled'], isTrue);
      expect(sniffing['destOverride'], ['http', 'tls', 'quic']);
      expect(sniffing['routeOnly'], isTrue);
    });
  });

  group('a rule pointing past the tunnel with the bypass', () {
    const cut = DpiStrategy(tls: DpiStream(split: ['1']));

    TrafficPolicy policyWith(RuleDirection direction) => TrafficPolicy(
      rulesEnabled: true,
      rules: [_rule(RuleKind.domain, 'rutracker.org', direction)],
    );

    Map<String, Object?>? dpiOutboundOf(Map<String, Object?> document) =>
        _outboundsOf(document)
            .where((outbound) => outbound['tag'] == XrayTags.directDpi)
            .firstOrNull;

    test('leaves by the outbound that writes its handshakes', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        policyWith(RuleDirection.bypassDpi),
        dpiStrategy: cut,
      );

      final rule = _rulesOf(document)
          .firstWhere((rule) => rule.containsKey('domain'));
      expect(rule['outboundTag'], XrayTags.directDpi);
      expect(dpiOutboundOf(document)?['protocol'], 'freedom');
    });

    test(
      'on desktop is a plain direct when the set gives the core nothing',
      () {
        final document = applyPolicyToXrayDocument(
          _document(),
          policyWith(RuleDirection.bypassDpi),
          dpiStrategy: const DpiStrategy(tls: DpiStream(disorder: true)),
          onDesktop: true,
        );

        expect(
          _rulesOf(document)
              .firstWhere((rule) => rule.containsKey('domain'))['outboundTag'],
          XrayTags.direct,
        );
        expect(dpiOutboundOf(document), isNull);
      },
    );

    test('a strategy refusing QUIC blocks its QUIC first', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        policyWith(RuleDirection.bypassDpi),
        dpiStrategy: const DpiStrategy(
          tls: DpiStream(split: ['1']),
          blockQuic: true,
        ),
      );

      final named = _rulesOf(document)
          .where((rule) => rule.containsKey('domain'))
          .toList();
      expect(named.map((rule) => rule['outboundTag']), [
        XrayTags.block,
        XrayTags.directDpi,
      ]);
      expect(named.first['protocol'], ['quic']);
      expect(named.first['domain'], named.last['domain']);
    });

    test('refusing QUIC alone keeps the outbound to stand behind', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        policyWith(RuleDirection.bypassDpi),
        dpiStrategy: const DpiStrategy(blockQuic: true),
      );

      expect(
        _rulesOf(document)
            .where((rule) => rule.containsKey('domain'))
            .map((rule) => rule['outboundTag']),
        [XrayTags.block, XrayTags.directDpi],
      );
      expect(dpiOutboundOf(document)?['protocol'], 'freedom');
    });

    test('on Android the app engine writes what the core could not', () {
      const disorder = DpiStrategy(tls: DpiStream(disorder: true));
      final document = applyPolicyToXrayDocument(
        _document(),
        policyWith(RuleDirection.bypassDpi),
        dpiStrategy: disorder,
      );

      expect(
        _rulesOf(document)
            .firstWhere((rule) => rule.containsKey('domain'))['outboundTag'],
        XrayTags.directDpi,
      );
      expect(dpiOutboundOf(document)?[xrayDpiField], {
        'tls': {'disorder': true},
      });
    });

    test('the outbound is there only while a rule points at it', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        policyWith(RuleDirection.bypass),
        dpiStrategy: cut,
      );

      expect(dpiOutboundOf(document), isNull);
    });

    test('the default leaves by it too', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypassDpi,
        ),
        dpiStrategy: cut,
      );

      expect(_rulesOf(document).last['outboundTag'], XrayTags.directDpi);
    });

    test('applied again, the outbound follows the strategy', () {
      final first = applyPolicyToXrayDocument(
        _document(),
        policyWith(RuleDirection.bypassDpi),
        dpiStrategy: cut,
      );
      final again = applyPolicyToXrayDocument(
        first,
        policyWith(RuleDirection.bypassDpi),
      );

      expect(dpiOutboundOf(again), isNull);
      expect(
        _outboundsOf(again).where((outbound) => outbound['tag'] == 'direct'),
        hasLength(1),
      );
    });
  });

  group('a document that names its server itself', () {
    Map<String, Object?> written(List<Object?> outbounds) =>
        applyPolicyToXrayDocument(
          <String, Object?>{..._document(), 'outbounds': outbounds},
          TrafficPolicy(
            rulesEnabled: true,
            defaultDirection: RuleDirection.bypass,
            tunnelOnlyDns: true,
            rules: [_rule(RuleKind.ip, '192.0.2.0/24', RuleDirection.tunnel)],
          ),
          resolvers: const ['1.1.1.1'],
          transport: DnsTransport.https,
        );
    const server = <String, Object?>{'protocol': 'vless', 'tag': 'eu-main'};
    const direct = <String, Object?>{'protocol': 'freedom', 'tag': 'direct'};

    test('is where a tunnelled rule leads, first in the document or not', () {
      for (final outbounds in [
        [server],
        [direct, server],
      ]) {
        final document = written(outbounds);

        final tags = {
          for (final outbound in _outboundsOf(document)) outbound['tag'],
        };
        expect(
          _rulesOf(document).map((rule) => rule['outboundTag']),
          everyElement(isIn(tags)),
        );
        expect(
          _rulesOf(document).firstWhere(
            (rule) => '${rule['ip']}' == '[192.0.2.0/24]',
          )['outboundTag'],
          'eu-main',
        );
        final dns = _outboundsOf(document)
            .firstWhere((outbound) => outbound['tag'] == XrayTags.dnsOut);
        expect(
          readObject(
            readObject(dns, 'streamSettings'),
            'sockopt',
          )['dialerProxy'],
          'eu-main',
        );
      }
    });

    test('gets a name where it had none', () {
      final document = written([
        direct,
        <String, Object?>{'protocol': 'vless'},
      ]);

      expect(_outboundsOf(document)[1]['tag'], XrayTags.proxy);
    });
  });

  group('a document that picks among servers', () {
    Map<String, Object?> balanced() => <String, Object?>{
      ..._document(),
      'routing': <String, Object?>{
        'balancers': <Object?>[
          <String, Object?>{
            'tag': 'auto',
            'selector': <Object?>['cand-01', 'cand-02'],
          },
        ],
        'rules': <Object?>[
          <String, Object?>{'network': 'tcp,udp', 'balancerTag': 'auto'},
        ],
      },
    };

    test('sends a tunnelled rule to the balancer rather than one server', () {
      final document = applyPolicyToXrayDocument(
        balanced(),
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [
            _rule(RuleKind.domain, 'kept.example', RuleDirection.tunnel),
            _rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass),
          ],
        ),
        bypassLocalNetwork: true,
        resolvers: const ['172.29.172.254'],
        heldInTunnel: const ['172.29.172.254'],
      );

      final rules = _rulesOf(document);
      final tunnelled = [
        for (final rule in rules)
          if (rule[ruleMarker] == true && rule['balancerTag'] == 'auto') rule,
      ];
      expect(tunnelled, hasLength(2));
      expect(
        tunnelled.every((rule) => !rule.containsKey('outboundTag')),
        isTrue,
      );
      expect(
        rules.where((rule) => rule['outboundTag'] == XrayTags.proxy),
        isEmpty,
      );
      expect(
        rules.where((rule) => rule['outboundTag'] == XrayTags.direct),
        isNotEmpty,
      );
      expect(rules.last, {'network': 'tcp,udp', 'balancerTag': 'auto'});
    });
  });

  group('a selector', () {
    const selector = TrafficSelector(
      id: 'video',
      name: 'Video',
      appPackages: ['com.example.tv'],
      appPaths: [r'C:\Apps\tv.exe'],
    );
    final policy = TrafficPolicy(
      rulesEnabled: true,
      selectors: const [selector],
      rules: [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'video.example',
          direction: RuleDirection.tunnel,
          selectorId: 'video',
        ),
        _rule(RuleKind.domain, 'mail.example', RuleDirection.tunnel),
      ],
    );
    const server = <String, Object?>{
      'protocol': 'vless',
      'tag': 'proxy',
      'settings': <String, Object?>{'address': '198.51.100.7'},
    };

    Map<String, Object?>? ruleTo(Map<String, Object?> document, String tag) =>
        _rulesOf(document)
            .where(
              (rule) =>
                  rule['outboundTag'] == tag || rule['balancerTag'] == tag,
            )
            .firstOrNull;

    test('sends its sites and its apps out through its own tag', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        policy,
        selectorExits: const {'video': SelectorThrough(server)},
      );

      final outbound = _outboundsOf(document)
          .singleWhere((each) => each['tag'] == 'sel-video');
      expect(outbound['protocol'], 'vless');
      expect(
        _rulesOf(document).where((rule) => rule['outboundTag'] == 'sel-video'),
        hasLength(2),
      );
      expect(_rulesOf(document).first['process'], [
        'com.example.tv',
      ], reason: 'the apps go ahead of the sites');
      expect(readStringList(ruleTo(document, 'proxy')!, 'domain'), [
        'full:mail.example',
      ]);
    });

    test('names a program by its path with forward slashes', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        policy,
        selectorExits: const {'video': SelectorDirect()},
        onDesktop: true,
      );

      expect(_rulesOf(document).first['process'], ['C:/Apps/tv.exe']);
    });

    test('holds its sites to its apps when it matches both', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        policy.copyWith(
          selectors: [selector.copyWith(match: SelectorMatch.all)],
        ),
        selectorExits: const {'video': SelectorBlock()},
      );

      final rule = ruleTo(document, 'sel-video')!;
      expect(readStringList(rule, 'domain'), ['full:video.example']);
      expect(rule['process'], ['com.example.tv']);
      expect(
        _rulesOf(document).where((rule) => rule['outboundTag'] == 'sel-video'),
        hasLength(1),
      );
    });

    group('matching both', () {
      final held = policy.copyWith(
        selectors: [selector.copyWith(match: SelectorMatch.all)],
        groups: const [
          RuleGroup(id: 'films', name: 'Films', selectorId: 'video'),
        ],
        rules: [
          TrafficRule(
            kind: RuleKind.domain,
            value: 'video.example',
            direction: RuleDirection.tunnel,
            groupId: 'films',
          ),
        ],
      );

      Map<String, Object?>? ruleOf(
        TrafficPolicy policy, {
        required bool onDesktop,
      }) => ruleTo(
        applyPolicyToXrayDocument(
          _document(),
          policy,
          selectorExits: const {'video': SelectorDirect()},
          onDesktop: onDesktop,
        ),
        'sel-video',
      );

      for (final onDesktop in [false, true]) {
        final where = onDesktop ? 'a computer' : 'a phone';

        test('takes nothing while its category is off on $where', () {
          final off = held.copyWith(
            groups: [held.groups.single.copyWith(enabled: false)],
          );

          expect(ruleOf(off, onDesktop: onDesktop), isNull);
          expect(ruleOf(held, onDesktop: onDesktop)?['domain'], [
            'full:video.example',
          ], reason: 'and takes its sites again once it is back');
        });

        test('takes nothing on $where with the apps of the other platform', () {
          final elsewhere = held.copyWith(
            selectors: [
              held.selectors.single.copyWith(
                appPackages: onDesktop ? null : const [],
                appPaths: onDesktop ? const [] : null,
              ),
            ],
          );

          expect(ruleOf(elsewhere, onDesktop: onDesktop), isNull);
        });
      }

      test('sends its apps or its sites alone where the other half was never '
          'given', () {
        final appsAlone = held.copyWith(groups: const [], rules: const []);
        final sitesAlone = held.copyWith(
          selectors: [
            held.selectors.single.copyWith(
              appPackages: const [],
              appPaths: const [],
            ),
          ],
        );

        final apps = ruleOf(appsAlone, onDesktop: false)!;
        final sites = ruleOf(sitesAlone, onDesktop: false)!;
        expect(apps['process'], ['com.example.tv']);
        expect(apps.containsKey('domain'), isFalse);
        expect(sites['domain'], ['full:video.example']);
        expect(sites.containsKey('process'), isFalse);
      });

      test('either way sends its apps past a category that is off', () {
        final any = held.copyWith(
          selectors: const [selector],
          groups: [held.groups.single.copyWith(enabled: false)],
        );

        expect(ruleOf(any, onDesktop: false)?['process'], ['com.example.tv']);
      });
    });

    test('direct resolves through the core, as the session would be asked '
        'again', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        policy,
        resolvers: const ['1.1.1.1'],
        selectorExits: const {'video': SelectorDirect()},
      );

      final outbound = _outboundsOf(document)
          .singleWhere((each) => each['tag'] == 'sel-video');
      expect(
        readObject(
          readObject(outbound, 'streamSettings'),
          'sockopt',
        )['domainStrategy'],
        'UseIP',
      );
    });

    test('keeps its tag from direct to block to a server', () {
      String protocolOf(SelectorExit exit) =>
          _outboundsOf(
                applyPolicyToXrayDocument(
                  _document(),
                  policy,
                  selectorExits: {'video': exit},
                ),
              ).singleWhere((each) => each['tag'] == 'sel-video')['protocol']!
              as String;

      expect(protocolOf(const SelectorDirect()), 'freedom');
      expect(protocolOf(const SelectorBlock()), 'blackhole');
      expect(protocolOf(const SelectorThrough(server)), 'vless');
    });

    test('balanced, goes to a balancer over its members, probed every '
        'minute', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        policy,
        selectorExits: const {
          'video': SelectorBalanced([
            SelectorThrough(server),
            SelectorThrough(server),
          ], probeUrl: 'https://example.com/204'),
        },
      );

      expect(
        [
          for (final outbound in _outboundsOf(document))
            if ('${outbound['tag']}'.startsWith('sel-')) outbound['tag'],
        ],
        ['sel-video-0', 'sel-video-1'],
      );
      final balancer = readObjectList(
        readObject(document, 'routing'),
        'balancers',
      ).single;
      expect(balancer['tag'], 'sel-video');
      expect(balancer['selector'], ['sel-video-']);
      expect(ruleTo(document, 'sel-video')!['balancerTag'], 'sel-video');
      final ping = readObject(
        readObject(document, 'burstObservatory'),
        'pingConfig',
      );
      expect(ping['destination'], 'https://example.com/204');
      expect(ping['interval'], '1m');
    });

    test('the session cannot carry enters the tunnel', () {
      final document = applyPolicyToXrayDocument(_document(), policy);

      expect(ruleTo(document, 'sel-video'), isNull);
      expect(
        readStringList(ruleTo(document, 'proxy')!, 'domain'),
        containsAll(['full:video.example', 'full:mail.example']),
      );
    });

    test('is left out of a document that picks among servers itself', () {
      final picking = {
        ..._document(),
        'burstObservatory': <String, Object?>{
          'subjectSelector': <String>['node'],
        },
      };

      final document = applyPolicyToXrayDocument(
        picking,
        policy,
        selectorExits: const {'video': SelectorDirect()},
      );

      expect(ruleTo(document, 'sel-video'), isNull);
      expect(readObject(document, 'burstObservatory')['subjectSelector'], [
        'node',
      ]);
    });

    test('is taken out again before the next policy is laid', () {
      final once = applyPolicyToXrayDocument(
        _document(),
        policy,
        selectorExits: const {
          'video': SelectorBalanced([
            SelectorThrough(server),
          ], probeUrl: 'https://a/204'),
        },
      );

      final again = applyPolicyToXrayDocument(once, TrafficPolicy());

      expect(
        _outboundsOf(again)
            .where((each) => '${each['tag']}'.startsWith('sel-')),
        isEmpty,
      );
      expect(again.containsKey('burstObservatory'), isFalse);
      expect(readObject(again, 'routing').containsKey('balancers'), isFalse);
    });

    Map<String, Object?> imported(String tag) => <String, Object?>{
      ..._document(),
      'outbounds': <Object?>[
        <String, Object?>{...server, 'tag': tag},
      ],
    };

    test('leaves an imported outbound named like one where it stood', () {
      final once = applyPolicyToXrayDocument(
        imported('sel-eu'),
        policy,
        selectorExits: const {'video': SelectorThrough(server)},
      );
      final again = withTrafficCounters(
        applyPolicyToXrayDocument(once, TrafficPolicy()),
      );

      expect(ruleTo(once, 'sel-eu')?['domain'], ['full:mail.example']);
      expect(ruleTo(once, 'sel-video')?['process'], ['com.example.tv']);
      expect(_outboundsOf(once).first['tag'], 'sel-eu');
      expect(
        [for (final outbound in _outboundsOf(again)) outbound['tag']],
        ['sel-eu', XrayTags.direct, XrayTags.block],
      );
    });

    test('leaves an imported balancer named like one where it stood', () {
      final balanced = <String, Object?>{
        ...imported('sel-eu'),
        'routing': <String, Object?>{
          'balancers': <Object?>[
            <String, Object?>{
              'tag': 'sel-auto',
              'selector': <Object?>['sel-'],
            },
          ],
          'rules': <Object?>[
            <String, Object?>{'network': 'tcp,udp', 'balancerTag': 'sel-auto'},
          ],
        },
      };

      final once = applyPolicyToXrayDocument(
        balanced,
        policy,
        selectorExits: const {'video': SelectorThrough(server)},
      );
      final again = applyPolicyToXrayDocument(once, TrafficPolicy());

      expect(
        [
          for (final rule in _rulesOf(once))
            if (rule[ruleMarker] == true) rule['balancerTag'],
        ],
        ['sel-auto'],
      );
      expect(readObject(again, 'routing'), {
        ...readObject(balanced, 'routing'),
        'domainStrategy': 'AsIs',
      });
    });

    test('takes another tag where the import holds its own', () {
      for (final taken in ['sel-video', 'sel-video-0']) {
        final document = applyPolicyToXrayDocument(
          imported(taken),
          policy,
          selectorExits: const {'video': SelectorDirect()},
        );

        expect(_outboundsOf(document).first['tag'], taken);
        expect(ruleTo(document, 'sel-video~2')?['process'], ['com.example.tv']);
        expect(ruleTo(document, taken)?['domain'], ['full:mail.example']);
      }
    });

    test('no rule leads to is not in the document', () {
      const auto = SelectorBalanced([
        SelectorThrough(server),
      ], probeUrl: 'https://a/204');
      Map<String, Object?> carrying(TrafficPolicy policy) =>
          applyPolicyToXrayDocument(
            _document(),
            policy,
            bypassLocalNetwork: true,
            selectorExits: const {
              'video': auto,
              'spare': SelectorThrough(server),
            },
          );
      List<Object?> selectorsIn(Map<String, Object?> document) => [
        for (final outbound in _outboundsOf(document))
          if ('${outbound['tag']}'.startsWith('sel-')) outbound['tag'],
      ];

      final off = carrying(policy.copyWith(rulesEnabled: false));
      final on = carrying(policy);

      expect(selectorsIn(off), isEmpty);
      expect(off.containsKey('burstObservatory'), isFalse);
      expect(readObject(off, 'routing').containsKey('balancers'), isFalse);
      expect(selectorsIn(on), ['sel-video-0']);
      expect(readObject(on, 'burstObservatory')['subjectSelector'], [
        'sel-video-',
      ]);
    });

    test('resolves names on the device for its own server alone', () {
      Map<String, Object?> resolving({
        required bool session,
        required bool selector,
      }) => applyPolicyToXrayDocument(
        _document(),
        policy,
        resolvers: const ['1.1.1.1'],
        namesOnDevice: session,
        selectorExits: {
          'video': SelectorThrough(server, namesOnDevice: selector),
        },
      );
      Map<Object?, Object?> strategies(Map<String, Object?> document) => {
        for (final outbound in _outboundsOf(document))
          outbound['tag']: ?outbound['targetStrategy'],
      };

      expect(strategies(resolving(session: true, selector: false)), {
        'proxy': 'UseIPv4v6',
      });
      expect(strategies(resolving(session: false, selector: true)), {
        'sel-video': 'UseIPv4v6',
      });
    });

    test('its rule tag reads back with the selector', () {
      const tag = XrayRuleTag(
        'domain',
        direction: RuleDirection.tunnel,
        selector: 'video',
      );

      expect(XrayRuleTag.parse(tag.toString()), tag);
      expect(XrayRuleTag.parse('amnezia:domain:tunnel'), isNot(tag));
    });
  });

  group('a document that already had rules of its own', () {
    Map<String, Object?> withForeignRules() => <String, Object?>{
      ..._document(),
      'routing': <String, Object?>{
        'domainStrategy': 'IPIfNonMatch',
        'rules': <Object?>[
          <String, Object?>{
            'type': 'field',
            'domain': <String>['full:kept.example'],
            'outboundTag': 'direct',
          },
        ],
      },
    };

    test('they are kept and ours go before them', () {
      final document = applyPolicyToXrayDocument(
        withForeignRules(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass)],
        ),
      );

      final rules = _rulesOf(document);
      expect(rules.first[ruleMarker], isTrue);
      expect(rules.last['domain'], ['full:kept.example']);
      expect(readObject(document, 'routing')['domainStrategy'], 'IPIfNonMatch');
    });

    test('a name is resolved before a catch-all past the tunnel takes it', () {
      String? strategyWith(RuleDirection byDefault) => readString(
        readObject(
          applyPolicyToXrayDocument(
            _document(),
            TrafficPolicy(
              rulesEnabled: true,
              defaultDirection: byDefault,
              rules: [_rule(RuleKind.geoip, 'de', RuleDirection.tunnel)],
              domainStrategy: DomainStrategy.ipIfNonMatch,
            ),
          ),
          'routing',
        ),
        'domainStrategy',
      );

      expect(strategyWith(RuleDirection.bypass), 'IPOnDemand');
      expect(strategyWith(RuleDirection.tunnel), 'IPIfNonMatch');
    });

    test('a chosen strategy wins over the one the document brought', () {
      final document = applyPolicyToXrayDocument(
        withForeignRules(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass)],
          domainStrategy: DomainStrategy.asIs,
        ),
      );

      expect(readObject(document, 'routing')['domainStrategy'], 'AsIs');
    });

    test('the choice reaches the document under the name the core uses', () {
      final document = applyPolicyToXrayDocument(
        <String, Object?>{},
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.geoip, 'ru', RuleDirection.bypass)],
          domainStrategy: DomainStrategy.ipIfNonMatch,
        ),
      );

      expect(readObject(document, 'routing')['domainStrategy'], 'IPIfNonMatch');
    });

    test('turning the policy off takes ours out and leaves theirs', () {
      final applied = applyPolicyToXrayDocument(
        withForeignRules(),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass)],
        ),
      );
      final cleared = applyPolicyToXrayDocument(applied, TrafficPolicy());

      expect(_rulesOf(cleared), hasLength(1));
      expect(_rulesOf(cleared).single['domain'], ['full:kept.example']);
    });
  });

  group('the resolver a name is asked at', () {
    const ResolverRule inside = ResolverRule(
      kind: RuleKind.zone,
      value: 'corp.example',
      resolver: '10.0.0.53',
    );

    Map<String, Object?> withRules(
      TrafficPolicy policy, {
      Map<String, Object?>? document,
    }) => applyPolicyToXrayDocument(
      document ?? _document(),
      policy,
      resolvers: const ['1.1.1.1', '1.0.0.1'],
    );

    List<Object?> serversOf(Map<String, Object?> document) =>
        readObject(document, 'dns')['servers'] as List<Object?>? ??
        const <Object?>[];

    test('a policy with no such rule leaves the document alone', () {
      final document = withRules(TrafficPolicy());

      expect(readObject(document, 'dns'), isEmpty);
      expect(
        readObjectList(document, 'outbounds').map((out) => out['tag']),
        isNot(contains(XrayTags.dnsOut)),
      );
    });

    test('a name goes before its zone and a zone before a wider one, however '
        'they were written', () {
      const wider = ResolverRule(
        kind: RuleKind.zone,
        value: 'example',
        resolver: '9.9.9.9',
      );
      const name = ResolverRule(
        kind: RuleKind.domain,
        value: 'corp.example',
        resolver: '8.8.8.8',
      );
      for (final written in const [
        [wider, inside, name],
        [name, inside, wider],
      ]) {
        final document = withRules(TrafficPolicy(resolverRules: written));

        expect(
          [
            for (final server in serversOf(document))
              if (server case {'domains': final Object domains}) domains,
          ],
          [
            ['full:corp.example'],
            ['domain:corp.example'],
            ['domain:example'],
          ],
        );
      }
    });

    test('a rule becomes a server, a tag and the two rules that act on it', () {
      final document = withRules(TrafficPolicy(resolverRules: [inside]));

      final server = serversOf(document).first! as Map<String, Object?>;
      expect(server['address'], '10.0.0.53');
      expect(server['domains'], ['domain:corp.example']);
      expect(server['tag'], '${resolverTagPrefix}0');
      expect(server['skipFallback'], isTrue);

      final rules = _rulesOf(document);
      expect(rules.first['inboundTag'], ['${resolverTagPrefix}0']);
      expect(rules.last['port'], 53);
      expect(rules.last['outboundTag'], XrayTags.dnsOut);
    });

    test('the query of a bypassed name leaves past the tunnel', () {
      final document = withRules(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            TrafficRule(
              kind: RuleKind.zone,
              value: 'corp.example',
              direction: RuleDirection.bypass,
            ),
          ],
          resolverRules: [inside],
        ),
      );

      expect(_rulesOf(document).first['outboundTag'], XrayTags.direct);
    });

    test('the query of a tunnelled name goes through the tunnel', () {
      final document = withRules(TrafficPolicy(resolverRules: [inside]));

      expect(_rulesOf(document).first['outboundTag'], XrayTags.proxy);
    });

    /// Left alone, the outbound answers non-address queries with empty success.
    test('the outbound passes on what it cannot hijack', () {
      final document = withRules(TrafficPolicy(resolverRules: [inside]));

      final outbound = readObjectList(
        document,
        'outbounds',
      ).firstWhere((out) => out['tag'] == XrayTags.dnsOut);
      final rules = readObject(outbound, 'settings')['rules']! as List<Object?>;
      expect((rules.first! as Map)['action'], 'hijack');
      expect((rules.first! as Map)['qType'], '1,28');
      expect((rules.last! as Map)['action'], 'direct');
    });

    /// The network drops Cloudflare's ECH, so a name leaving the tunnel gets no
    /// HTTPS record and its browser writes the name in the open.
    test('a name leaving the tunnel is answered no HTTPS record', () {
      final document = withRules(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_rule(RuleKind.zone, 'corp.example', RuleDirection.tunnel)],
          resolverRules: const [inside],
        ),
      );

      final outbound = readObjectList(
        document,
        'outbounds',
      ).firstWhere((out) => out['tag'] == XrayTags.dnsOut);
      final rules = readObject(outbound, 'settings')['rules']! as List<Object?>;
      expect(rules.sublist(1, rules.length - 1), [
        {
          'action': 'direct',
          'qType': '65',
          'domain': ['domain:corp.example'],
        },
        {'action': 'return', 'qType': '65'},
      ]);
    });

    group('of a name a list or a category holds', () {
      final digest = 'a' * 64;
      const index = RuleListIndex(names: {}, zones: {'corp.example'});

      Object? wayOf(
        RuleDirection listed, {
        (RuleKind, String)? of,
        List<TrafficRule> also = const [],
      }) {
        final set = of ?? (RuleKind.list, digest);
        final document = applyPolicyToXrayDocument(
          _document(),
          TrafficPolicy(
            rulesEnabled: true,
            defaultDirection: listed == RuleDirection.tunnel
                ? RuleDirection.bypass
                : RuleDirection.tunnel,
            rules: [_rule(set.$1, set.$2, listed), ...also],
            resolverRules: const [
              ResolverRule(
                kind: RuleKind.domain,
                value: 'git.corp.example',
                resolver: '9.9.9.9',
              ),
            ],
          ),
          resolvers: const ['1.1.1.1'],
          resolverSets: (
            lists: (asked) => asked == digest ? index : null,
            categories: (code, _, _) => code == 'work',
          ),
        );
        return readObjectList(
          readObject(document, 'routing'),
          'rules',
        ).firstWhere(
          (rule) => switch (rule['inboundTag']) {
            [final String tag] => tag.startsWith(resolverTagPrefix),
            _ => false,
          },
        )['outboundTag'];
      }

      test('its resolver is asked the way the list sends it', () {
        expect(wayOf(RuleDirection.tunnel), XrayTags.proxy);
        expect(wayOf(RuleDirection.bypass), XrayTags.direct);
      });

      test('its resolver is asked the way the category sends it', () {
        const category = (RuleKind.geosite, 'work');

        expect(wayOf(RuleDirection.tunnel, of: category), XrayTags.proxy);
        expect(wayOf(RuleDirection.bypass, of: category), XrayTags.direct);
      });

      test('a rule written closer to the name decides over the list', () {
        final byHand = _rule(
          RuleKind.domain,
          'git.corp.example',
          RuleDirection.bypass,
        );

        expect(wayOf(RuleDirection.tunnel, also: [byHand]), XrayTags.direct);
      });
    });

    test('the servers of the session answer every other name', () {
      final document = withRules(TrafficPolicy(resolverRules: [inside]));

      expect(serversOf(document).skip(1), [
        {'address': '1.1.1.1', 'tag': '${upstreamTagPrefix}0'},
        {
          'address': '1.0.0.1',
          'tag': '${upstreamTagPrefix}1',
          'finalQuery': true,
        },
      ]);
    });

    /// The core's own query, caught by the port rule, would come back to
    /// `dns-out`, which dials it by itself past routing and the tunnel.
    test("the port is taken over only from the session's inbound", () {
      final document = withRules(TrafficPolicy(resolverRules: [inside]));

      expect(
        readObjectList(document, 'inbounds').single['tag'],
        XrayTags.sessionIn,
      );
      expect(_rulesOf(document).last, containsPair('port', 53));
      expect(_rulesOf(document).last['inboundTag'], <String>[
        XrayTags.sessionIn,
      ]);
    });

    test('the tag the document gave its inbound is the one matched', () {
      final document = withRules(
        TrafficPolicy(resolverRules: [inside]),
        document: {
          ..._document(),
          'inbounds': <Object?>[
            <String, Object?>{
              'port': 10808,
              'protocol': 'socks',
              'tag': 'socks-in',
            },
          ],
        },
      );

      expect(readObjectList(document, 'inbounds').single['tag'], 'socks-in');
      expect(_rulesOf(document).last['inboundTag'], <String>['socks-in']);
    });

    test('the servers a document came with are kept behind ours', () {
      final document = withRules(
        TrafficPolicy(resolverRules: [inside]),
        document: {
          ..._document(),
          'dns': <String, Object?>{
            'servers': <Object?>['9.9.9.9'],
            'queryStrategy': 'UseIPv4',
          },
        },
      );

      expect(
        serversOf(document)
            .skip(1)
            .map((server) => server is Map ? server['tag'] : server),
        ['${upstreamTagPrefix}0', '${upstreamTagPrefix}1', '9.9.9.9'],
      );
      expect(readObject(document, 'dns')['queryStrategy'], 'UseIPv4');
    });

    test('applying it again replaces what it put in', () {
      final once = withRules(TrafficPolicy(resolverRules: [inside]));
      final twice = applyPolicyToXrayDocument(
        once,
        TrafficPolicy(resolverRules: [inside]),
        resolvers: const ['1.1.1.1'],
      );

      expect(serversOf(twice).whereType<Map<Object?, Object?>>(), hasLength(2));
      expect(_rulesOf(twice), hasLength(2));
    });

    test('taking the rules away takes the servers with them', () {
      final applied = withRules(TrafficPolicy(resolverRules: [inside]));
      final cleared = applyPolicyToXrayDocument(applied, TrafficPolicy());

      expect(serversOf(cleared), isEmpty);
      expect(_rulesOf(cleared), isEmpty);
    });

    test('a rule that is switched off puts nothing in', () {
      final document = withRules(
        TrafficPolicy(
          resolverRules: [
            ResolverRule(
              kind: RuleKind.domain,
              value: 'off.example',
              resolver: '10.0.0.53',
              enabled: false,
            ),
          ],
        ),
      );

      expect(readObject(document, 'dns'), isEmpty);
    });
  });

  group('how the resolvers of the session are reached', () {
    Map<String, Object?> withTransport(
      DnsTransport transport, {
      TrafficPolicy policy = TrafficPolicy.empty,
      List<String> resolvers = const ['1.1.1.1', '1.0.0.1'],
      Map<String, Object?>? document,
    }) => applyPolicyToXrayDocument(
      document ?? _document(),
      policy,
      resolvers: resolvers,
      transport: transport,
    );

    List<Object?> serversOf(Map<String, Object?> document) =>
        readObject(document, 'dns')['servers'] as List<Object?>? ??
        const <Object?>[];

    test('the open transport leaves the document alone', () {
      expect(readObject(withTransport(DnsTransport.plain), 'dns'), isEmpty);
    });

    /// The core has no DNS-over-TLS, and DoH would change the protocol.
    test('DNS-over-TLS is not something the core has', () {
      expect(readObject(withTransport(DnsTransport.tls), 'dns'), isEmpty);
    });

    test('DNS-over-HTTPS becomes a server per resolver, in URL form', () {
      final servers = serversOf(withTransport(DnsTransport.https))
          .cast<Map<String, Object?>>();

      expect(servers.map((server) => server['address']), [
        'https://1.1.1.1/dns-query',
        'https://1.0.0.1/dns-query',
      ]);
      expect(servers.map((server) => server['tag']), [
        '${upstreamTagPrefix}0',
        '${upstreamTagPrefix}1',
      ]);
    });

    test('the last of them stops the core from asking anybody else', () {
      final servers = serversOf(withTransport(DnsTransport.https))
          .cast<Map<String, Object?>>();

      expect(servers.first['finalQuery'], isNull);
      expect(servers.last['finalQuery'], isTrue);
    });

    /// A lookup carries its server's tag, so a rule on the tag routes the query.
    test('the queries travel the way everything else of the session does', () {
      final rules = _rulesOf(withTransport(DnsTransport.https));

      expect(rules.first['inboundTag'], [
        '${upstreamTagPrefix}0',
        '${upstreamTagPrefix}1',
      ]);
      expect(rules.first['outboundTag'], XrayTags.proxy);

      final past = _rulesOf(
        withTransport(
          DnsTransport.https,
          policy: TrafficPolicy(
            rulesEnabled: true,
            defaultDirection: RuleDirection.bypass,
          ),
        ),
      );
      expect(past.first['outboundTag'], XrayTags.direct);
    });

    test('rules switched off leave the queries in the tunnel, whatever default '
        'and rules they keep', () {
      for (final kept in [RuleDirection.bypass, RuleDirection.bypassDpi]) {
        final policy = TrafficPolicy(
          defaultDirection: kept,
          rules: [_rule(RuleKind.zone, 'corp.example', RuleDirection.bypass)],
          resolverRules: const [
            ResolverRule(
              kind: RuleKind.zone,
              value: 'files.corp.example',
              resolver: '10.0.0.53',
            ),
            ResolverRule(
              kind: RuleKind.domain,
              value: 'other.example',
              resolver: '9.9.9.9',
            ),
          ],
        );

        final rules = _rulesOf(
          withTransport(DnsTransport.https, policy: policy),
        );

        expect(
          [
            for (final rule in rules)
              if (rule['port'] == null)
                '${rule['inboundTag']} ${rule['outboundTag']}',
          ],
          [
            '[${resolverTagPrefix}0] ${XrayTags.proxy}',
            '[${resolverTagPrefix}1] ${XrayTags.proxy}',
            '[${upstreamTagPrefix}0, ${upstreamTagPrefix}1] ${XrayTags.proxy}',
          ],
          reason: kept.name,
        );
      }
    });

    /// `quic+local` dials through the system, not the core's routing.
    test('DNS-over-QUIC is dialled locally and routed by nothing', () {
      final document = withTransport(DnsTransport.quic);

      final servers = serversOf(document).cast<Map<String, Object?>>();
      expect(servers.first['address'], 'quic+local://1.1.1.1');

      final rules = _rulesOf(document);
      expect(rules.first['port'], 53);
      expect(rules.first['outboundTag'], XrayTags.dnsOut);
    });

    test('an address of the second family is bracketed in the URL', () {
      final servers = serversOf(
        withTransport(
          DnsTransport.https,
          resolvers: const ['2606:4700:4700::1111'],
        ),
      ).cast<Map<String, Object?>>();

      expect(
        servers.single['address'],
        'https://[2606:4700:4700::1111]/dns-query',
      );
    });

    test('the capture of port 53 and the outbound it needs are added', () {
      final document = withTransport(DnsTransport.https);

      expect(
        readObjectList(document, 'outbounds').map((out) => out['tag']),
        contains(XrayTags.dnsOut),
      );
      expect(_rulesOf(document).map((rule) => rule['port']), contains(53));
    });

    test('a rule about a name is asked before the pair, and theirs last', () {
      final document = withTransport(
        DnsTransport.https,
        policy: TrafficPolicy(
          resolverRules: [
            ResolverRule(
              kind: RuleKind.zone,
              value: 'corp.example',
              resolver: '10.0.0.53',
            ),
          ],
        ),
        document: <String, Object?>{
          ..._document(),
          'dns': <String, Object?>{
            'servers': <Object?>['8.8.8.8'],
          },
        },
      );

      final servers = serversOf(document);
      expect((servers[0]! as Map)['tag'], '${resolverTagPrefix}0');
      expect((servers[1]! as Map)['tag'], '${upstreamTagPrefix}0');
      expect(servers.last, '8.8.8.8');
    });

    test('applying it again replaces what it put in', () {
      final once = withTransport(DnsTransport.https);
      final twice = applyPolicyToXrayDocument(
        once,
        TrafficPolicy(),
        resolvers: const ['1.1.1.1', '1.0.0.1'],
        transport: DnsTransport.https,
      );

      expect(serversOf(twice).length, 2);
      expect(_rulesOf(twice).length, _rulesOf(once).length);
    });

    test('going back to the open transport takes the servers out', () {
      final applied = withTransport(DnsTransport.https);
      final cleared = applyPolicyToXrayDocument(applied, TrafficPolicy());

      expect(serversOf(cleared), isEmpty);
      expect(_rulesOf(cleared), isEmpty);
    });
  });

  group('DNS kept inside the tunnel', () {
    const leaving = TrafficPolicy.of(
      session: SessionPolicy(
        rules: SessionRules(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
        ),
        dns: SessionDns(tunnelOnlyDns: true),
      ),
    );

    Map<String, Object?> applied(
      DnsTransport transport, {
      TrafficPolicy policy = leaving,
      Map<String, Object?>? document,
    }) => applyPolicyToXrayDocument(
      document ?? _document(),
      policy,
      resolvers: const ['1.1.1.1'],
      transport: transport,
    );

    Map<String, Object?> routedFrom(
      Map<String, Object?> document,
      String tag,
    ) => _rulesOf(document).singleWhere(
      (rule) => switch (rule['inboundTag']) {
        final List<Object?> tags => tags.contains(tag),
        _ => false,
      },
    );

    test('a public resolver is held in the tunnel ahead of the default', () {
      final rules = _rulesOf(applied(DnsTransport.plain));

      expect(rules.first['ip'], <String>['1.1.1.1/32']);
      expect(rules.first['outboundTag'], XrayTags.proxy);
      expect(rules.last['outboundTag'], XrayTags.direct);
    });

    test('DNS-over-HTTPS goes into the tunnel whatever the default', () {
      final rule = routedFrom(
        applied(DnsTransport.https),
        '${upstreamTagPrefix}0',
      );

      expect(rule['outboundTag'], XrayTags.proxy);
    });

    /// `quic+local` dials past the tunnel, so it is left out.
    test('DNS-over-QUIC is not dialled past the tunnel', () {
      final dns = readObject(applied(DnsTransport.quic), 'dns');
      final servers = dns['servers'] as List<Object?>? ?? const <Object?>[];

      expect(
        servers.map((server) => server.toString()),
        everyElement(isNot(contains('quic+local'))),
      );
    });

    test(
      'queries of the core itself are tagged and routed into the tunnel',
      () {
        final document = applied(DnsTransport.https);

        expect(readObject(document, 'dns')['tag'], coreDnsTag);
        expect(routedFrom(document, coreDnsTag)['outboundTag'], XrayTags.proxy);
      },
    );

    test('a tag the document gave its DNS is the one routed', () {
      final document = applied(
        DnsTransport.https,
        document: <String, Object?>{
          ..._document(),
          'dns': <String, Object?>{
            'tag': 'theirs',
            'servers': <Object?>['8.8.8.8'],
          },
        },
      );

      expect(readObject(document, 'dns')['tag'], 'theirs');
      expect(routedFrom(document, 'theirs')['outboundTag'], XrayTags.proxy);
    });

    test('the queries the core does not answer leave through the tunnel', () {
      final dnsOut = _outboundsOf(applied(DnsTransport.https))
          .firstWhere((out) => out['tag'] == XrayTags.dnsOut);

      expect(
        readObject(
          readObject(dnsOut, 'streamSettings'),
          'sockopt',
        )['dialerProxy'],
        XrayTags.proxy,
      );
    });

    Map<String, Object?> theirDns({Map<String, Object?>? sockopt}) =>
        <String, Object?>{
          'protocol': 'dns',
          'tag': 'their-dns',
          if (sockopt != null)
            'streamSettings': <String, Object?>{'sockopt': sockopt},
        };

    Map<String, Object?> withTheirDns(
      Map<String, Object?> outbound,
    ) => <String, Object?>{
      ..._document(),
      'outbounds': <Object?>[..._document()['outbounds']! as List, outbound],
    };

    Object? dialerOf(Map<String, Object?> document, String tag) => readObject(
      readObject(
        _outboundsOf(document).firstWhere((out) => out['tag'] == tag),
        'streamSettings',
      ),
      'sockopt',
    )['dialerProxy'];

    test('a dns outbound the document brought leaves through the tunnel', () {
      final document = applied(
        DnsTransport.https,
        document: withTheirDns(theirDns()),
      );

      expect(dialerOf(document, 'their-dns'), XrayTags.proxy);
    });

    test('so does it where the policy adds nothing else', () {
      final document = applyPolicyToXrayDocument(
        withTheirDns(theirDns()),
        TrafficPolicy(tunnelOnlyDns: true),
      );

      expect(dialerOf(document, 'their-dns'), XrayTags.proxy);
    });

    test('a dialer the document named for it is kept', () {
      final document = applied(
        DnsTransport.https,
        document: withTheirDns(
          theirDns(sockopt: <String, Object?>{'dialerProxy': 'chain'}),
        ),
      );

      expect(dialerOf(document, 'their-dns'), 'chain');
    });

    test('switched off again, both dialers are taken back', () {
      final once = applied(
        DnsTransport.https,
        document: withTheirDns(
          theirDns(sockopt: <String, Object?>{'mark': 255}),
        ),
      );
      final twice = applyPolicyToXrayDocument(
        once,
        leaving.copyWith(tunnelOnlyDns: false),
        resolvers: const ['1.1.1.1'],
        transport: DnsTransport.https,
      );

      expect(dialerOf(twice, XrayTags.dnsOut), isNull);
      expect(dialerOf(twice, 'their-dns'), isNull);
      final theirs = _outboundsOf(twice)
          .firstWhere((out) => out['tag'] == 'their-dns');
      expect(readObject(readObject(theirs, 'streamSettings'), 'sockopt'), {
        'mark': 255,
      });
      expect(theirs, isNot(contains(ruleMarker)));
    });

    test('without the switch nothing of this is written', () {
      final document = applied(
        DnsTransport.https,
        policy: leaving.copyWith(tunnelOnlyDns: false),
      );

      expect(readObject(document, 'dns')['tag'], isNull);
      final dnsOut = _outboundsOf(document)
          .firstWhere((out) => out['tag'] == XrayTags.dnsOut);
      expect(dnsOut['streamSettings'], isNull);
    });

    test('applying it again leaves one tag and one rule', () {
      final once = applied(DnsTransport.https);
      final twice = applyPolicyToXrayDocument(
        once,
        leaving.copyWith(tunnelOnlyDns: false),
        resolvers: const ['1.1.1.1'],
        transport: DnsTransport.https,
      );

      expect(readObject(twice, 'dns')['tag'], isNull);
    });
  });

  group('a name some rule is about', () {
    final TrafficPolicy aboutNames = TrafficPolicy(
      rulesEnabled: true,
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'example.org',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.ip,
          value: '192.0.2.0/24',
          direction: RuleDirection.bypass,
        ),
      ],
    );

    Map<String, Object?> withNames(
      TrafficPolicy policy, {
      List<String> resolvers = const ['1.1.1.1'],
      Map<String, Object?>? document,
    }) => applyPolicyToXrayDocument(
      document ?? _document(),
      policy,
      resolvers: resolvers,
    );

    List<Map<String, Object?>> serversOf(Map<String, Object?> document) =>
        readObjectList(readObject(document, 'dns'), 'servers');

    Map<String, Object?>? fakeServerOf(Map<String, Object?> document) =>
        serversOf(document)
            .where((server) => server['tag'] == fakeDnsTag)
            .firstOrNull;

    // ECH leaves only the cover name in the ClientHello.
    test('is answered out of the pool, and only the names get it', () {
      final document = withNames(aboutNames);

      final server = fakeServerOf(document);
      expect(server?['address'], 'fakedns');
      expect(server?['domains'], ['domain:example.org']);
      expect(server?['skipFallback'], isTrue);
      expect(document['fakeDns'], [
        {'ipPool': fakeDnsPool, 'poolSize': 65535},
      ]);
      expect(
        _rulesOf(document).map((rule) => rule['outboundTag']),
        contains(XrayTags.dnsOut),
      );
    });

    test('written twice is faked once, as its route is', () {
      final document = withNames(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _rule(RuleKind.zone, 'example.org', RuleDirection.bypass),
            _rule(RuleKind.domain, 'a.example', RuleDirection.tunnel),
            _rule(RuleKind.zone, 'example.org', RuleDirection.tunnel),
          ],
        ),
      );

      expect(fakeServerOf(document)?['domains'], [
        'domain:example.org',
        'full:a.example',
      ]);
      expect(
        [
          for (final rule in _rulesOf(document))
            if (rule['domain'] case final List<Object?> names)
              (names.single, rule['outboundTag']),
        ],
        [
          ('full:a.example', XrayTags.proxy),
          ('domain:example.org', XrayTags.direct),
        ],
      );
    });

    test('is read back into its name by sniffing', () {
      final sniffing = readObject(
        readObjectList(withNames(aboutNames), 'inbounds').first,
        'sniffing',
      );

      expect(sniffing['destOverride'], ['http', 'tls', 'quic', 'fakedns']);
      expect(sniffing['routeOnly'], isTrue);
    });

    // The system resolver of the device is this very session.
    test('is resolved again by the core when it leaves past the tunnel', () {
      final direct = _outboundsOf(withNames(aboutNames))
          .firstWhere((outbound) => outbound['tag'] == XrayTags.direct);

      expect(
        readObject(readObject(direct, 'streamSettings'), 'sockopt'),
        containsPair('domainStrategy', 'UseIP'),
      );
      expect(readObject(direct, 'settings'), isNot(contains('domainStrategy')));
    });

    test('keeps the resolver a rule named for it', () {
      final document = withNames(
        aboutNames.copyWith(
          resolverRules: const [
            ResolverRule(
              kind: RuleKind.zone,
              value: 'example.org',
              resolver: '10.0.0.53',
            ),
          ],
        ),
      );

      expect(serversOf(document).map((server) => server['tag']), [
        '${resolverTagPrefix}0',
        fakeDnsTag,
        '${upstreamTagPrefix}0',
      ]);
    });

    test('is not faked without a server to resolve it after', () {
      final document = withNames(aboutNames, resolvers: const []);

      expect(fakeServerOf(document), isNull);
      expect(document, isNot(contains('fakeDns')));
    });

    test('a policy about addresses alone fakes nothing', () {
      final document = withNames(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.ip, '192.0.2.0/24', RuleDirection.bypass)],
        ),
      );

      expect(readObject(document, 'dns'), isEmpty);
      expect(document, isNot(contains('fakeDns')));
    });

    test('a pool the document brought is its own and stays', () {
      const theirs = <Object?>[
        <String, Object?>{'ipPool': '198.18.0.0/16', 'poolSize': 100},
      ];
      final document = withNames(
        aboutNames,
        document: {..._document(), 'fakeDns': theirs},
      );
      final cleared = applyPolicyToXrayDocument(document, TrafficPolicy());

      expect(document['fakeDns'], theirs);
      expect(cleared['fakeDns'], theirs);
    });

    test('applying it again leaves one server and one pool', () {
      final twice = withNames(aboutNames, document: withNames(aboutNames));

      expect(
        serversOf(twice).where((server) => server['tag'] == fakeDnsTag),
        hasLength(1),
      );
      expect(twice['fakeDns'], hasLength(1));
    });

    test('switching the rules off takes the pool and the server out', () {
      final cleared = applyPolicyToXrayDocument(
        withNames(aboutNames),
        aboutNames.copyWith(rulesEnabled: false),
      );

      expect(fakeServerOf(cleared), isNull);
      expect(cleared, isNot(contains('fakeDns')));
    });
  });

  // The server's Tor is reached by name, an address would have nothing to route by.
  group('an onion name on a server running Tor', () {
    Map<String, Object?> withOnion(
      TrafficPolicy policy, {
      bool onionThroughTor = true,
      List<String> resolvers = const ['1.1.1.1'],
    }) => applyPolicyToXrayDocument(
      _document(),
      policy,
      resolvers: resolvers,
      onionThroughTor: onionThroughTor,
    );

    List<Object?>? fakedOf(Map<String, Object?> document) =>
        readObjectList(readObject(document, 'dns'), 'servers')
                .where((server) => server['tag'] == fakeDnsTag)
                .firstOrNull?['domains']
            as List<Object?>?;

    test('is answered out of the pool and read back by sniffing', () {
      final document = withOnion(TrafficPolicy());

      expect(fakedOf(document), ['domain:onion']);
      expect(
        readObject(
          readObjectList(document, 'inbounds').first,
          'sniffing',
        )['destOverride'],
        contains('fakedns'),
      );
    });

    test('goes into the tunnel whatever the default says', () {
      final document = withOnion(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypass,
          rules: [_rule(RuleKind.zone, 'example.org', RuleDirection.tunnel)],
        ),
      );
      final onion = _rulesOf(document).firstWhere(
        (rule) => readStringList(rule, 'domain').contains('domain:onion'),
      );

      expect(onion['outboundTag'], XrayTags.proxy);
      expect(
        _rulesOf(document).indexOf(onion),
        lessThan(
          _rulesOf(document).indexWhere(
            (rule) => rule['network'] == 'tcp,udp' && rule['port'] == null,
          ),
        ),
      );
    });

    test('rides beside the names the rules fake', () {
      final document = withOnion(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'example.org', RuleDirection.bypass)],
        ),
      );

      expect(fakedOf(document), ['domain:example.org', 'domain:onion']);
    });

    test('a server without Tor leaves the session as it was', () {
      final document = withOnion(TrafficPolicy(), onionThroughTor: false);

      expect(readObject(document, 'dns'), isEmpty);
      expect(document, isNot(contains('fakeDns')));
    });

    test('is not faked without a server to resolve the rest', () {
      final document = withOnion(TrafficPolicy(), resolvers: const []);

      expect(fakedOf(document), isNull);
    });
  });

  // The service's core contract test hands this output to the core itself.
  group('what the core is handed', () {
    const String fixture = 'test/data/config/xray_policy_document.json';

    Map<String, Object?> everything() => applyPolicyToXrayDocument(
      <String, Object?>{
        ..._document(),
        'outbounds': <Object?>[
          <String, Object?>{
            'protocol': 'vless',
            'settings': <String, Object?>{
              'address': _endpoint,
              'port': 443,
              'id': 'b831381d-6324-4d53-ad4f-8cda48b30811',
              'encryption': 'none',
            },
            'streamSettings': <String, Object?>{
              'network': 'tcp',
              'security': 'tls',
              'tlsSettings': <String, Object?>{'serverName': 'entry.example'},
            },
          },
        ],
      },
      TrafficPolicy(
        rulesEnabled: true,
        selectors: const [
          TrafficSelector(
            id: 'video',
            name: 'Video',
            appPaths: [r'C:\Apps\tv.exe'],
          ),
        ],
        rules: [
          TrafficRule(
            kind: RuleKind.domain,
            value: 'video.example',
            direction: RuleDirection.tunnel,
            selectorId: 'video',
          ),
          TrafficRule(
            kind: RuleKind.zone,
            value: 'example.org',
            direction: RuleDirection.bypass,
          ),
          // A second rule of one kind and direction repeats the first tag.
          TrafficRule(
            kind: RuleKind.zone,
            value: 'cdn.example.org',
            direction: RuleDirection.bypass,
          ),
          TrafficRule(
            kind: RuleKind.domain,
            value: 'shaped.example',
            direction: RuleDirection.bypassDpi,
          ),
          TrafficRule(
            kind: RuleKind.regex,
            value: r'^ads\.',
            direction: RuleDirection.block,
          ),
          TrafficRule(
            kind: RuleKind.regex,
            value: r'^cdn\.',
            direction: RuleDirection.tunnel,
          ),
          TrafficRule(
            kind: RuleKind.regex,
            value: r'^track\.',
            direction: RuleDirection.block,
          ),
          TrafficRule(
            kind: RuleKind.ip,
            value: '192.0.2.0/24',
            direction: RuleDirection.bypass,
          ),
          TrafficRule(
            kind: RuleKind.ip,
            value: '198.51.100.0/25',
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
        tunnelOnlyDns: true,
      ),
      bypassLocalNetwork: true,
      resolvers: const ['1.1.1.1', '1.0.0.1'],
      transport: DnsTransport.https,
      dpiStrategy: const DpiStrategy(
        maxSegment: 40,
        datagram: DpiFake(payload: 'QUIC'),
        blockQuic: true,
      ),
      namesOnDevice: true,
      selectorExits: const {
        'video': SelectorBalanced([
          SelectorThrough(<String, Object?>{
            'protocol': 'vless',
            'settings': <String, Object?>{
              'address': '198.51.100.9',
              'port': 443,
              'id': '5783a3e7-e373-51cd-8642-c83782b807c5',
              'encryption': 'none',
            },
            'streamSettings': <String, Object?>{
              'network': 'tcp',
              'security': 'tls',
              'tlsSettings': <String, Object?>{'serverName': 'other.example'},
            },
          }),
        ], probeUrl: 'https://probe.example/204'),
      },
      // The desktop service's core reads this document.
      onDesktop: true,
    );

    test('every addition of a policy is in the document the core reads', () {
      final written = const JsonEncoder.withIndent('  ').convert(everything());
      final file = File(fixture);
      if (Platform.environment['UPDATE_FIXTURES'] == '1') {
        file.writeAsStringSync('$written\n');
      }

      expect(
        file.readAsStringSync().trim(),
        written,
        reason:
            'rerun with UPDATE_FIXTURES=1 and then the go test that reads it',
      );
    });

    /// Each rule of a case goes its own way, which tells in the core's answer
    /// the one that decided.
    test('the shared cases of names are there for the core to decide', () {
      const shared = 'server/netkit/nameindex/testdata/name_rule_cases.json';
      final cases = readObjectList(
        decodeJsonObject(File(shared).readAsStringSync())!,
        'cases',
      );
      expect(cases, isNotEmpty);
      const directions = [
        RuleDirection.bypass,
        RuleDirection.block,
        RuleDirection.tunnel,
      ];
      final decided = [
        for (final entry in cases)
          <String, Object?>{
            'about': entry['about'],
            'asked': entry['asked'],
            'direction': switch (entry['decides']! as int) {
              < 0 => null,
              final decides => directions[decides].name,
            },
            'document': applyPolicyToXrayDocument(
              <String, Object?>{
                ..._document(),
                'outbounds': <Object?>[
                  <String, Object?>{
                    'protocol': 'freedom',
                    'settings': <String, Object?>{},
                  },
                ],
              },
              TrafficPolicy(
                rulesEnabled: true,
                rules: [
                  for (final (index, rule) in readObjectList(
                    entry,
                    'rules',
                  ).indexed)
                    TrafficRule(
                      kind: RuleKind.values.byName(rule['kind']! as String),
                      value: rule['value']! as String,
                      direction: directions[index],
                      flow: FlowCondition.of(
                        network: enumNamed(
                          RuleNetwork.values,
                          readString(rule, 'network'),
                        ),
                      ),
                    ),
                ],
              ),
              onDesktop: true,
            ),
          },
      ];
      final written = const JsonEncoder.withIndent('  ')
          .convert(<String, Object?>{'cases': decided});
      final file = File('test/data/config/xray_name_cases.json');
      if (Platform.environment['UPDATE_FIXTURES'] == '1') {
        file.writeAsStringSync('$written\n');
      }

      expect(
        file.readAsStringSync().trim(),
        written,
        reason:
            'rerun with UPDATE_FIXTURES=1 and then the go test that reads it',
      );
    });

    test('a chain through a second server is in the document too', () {
      final exit = <String, Object?>{
        'outbounds': <Object?>[
          <String, Object?>{
            'protocol': 'vless',
            'settings': <String, Object?>{
              'address': '198.51.100.7',
              'port': 443,
              'id': 'f2b4a1c6-0d7e-4f1a-9b3c-5e8d2a7f4c10',
              'encryption': 'none',
            },
            'streamSettings': <String, Object?>{
              'network': 'tcp',
              'security': 'tls',
              'tlsSettings': <String, Object?>{'serverName': 'exit.example'},
            },
          },
        ],
      };
      final chained = withChainedEntry(everything(), [exit, exit, exit]);
      final longer = withRangesLeavingBy(
        withServerDoors(withChainDoor(chained, ChainDoor.between('b', 'c')), {
          'chain-stay~1': ChainDoor.between('a', 'b'),
        }),
        {
          'chain-stay~1': ['192.0.2.0/24'],
          chainedXrayTag(1): ['203.0.113.0/24'],
        },
      );
      final written = const JsonEncoder.withIndent('  ').convert(longer);
      final file = File('test/data/config/xray_chained_document.json');
      if (Platform.environment['UPDATE_FIXTURES'] == '1') {
        file.writeAsStringSync('$written\n');
      }

      expect(
        file.readAsStringSync().trim(),
        written,
        reason:
            'rerun with UPDATE_FIXTURES=1 and then the go test that reads it',
      );
    });
  });

  group('names resolved on the device', () {
    Map<String, Object?> resolving(
      Map<String, Object?> document, {
      bool namesOnDevice = true,
      List<String> resolvers = const ['1.1.1.1'],
    }) => applyPolicyToXrayDocument(
      document,
      TrafficPolicy(),
      resolvers: resolvers,
      namesOnDevice: namesOnDevice,
    );

    Object? strategyOf(Map<String, Object?> document, String tag) =>
        _outboundsOf(document)
            .firstWhere((outbound) => outbound['tag'] == tag)['targetStrategy'];

    test('hand the server an address for what a program named', () {
      final document = resolving(_document());

      expect(strategyOf(document, XrayTags.proxy), 'UseIPv4v6');
      expect(
        readObjectList(
          readObject(document, 'dns'),
          'servers',
        ).map((server) => server['address']),
        ['1.1.1.1'],
      );
    });

    test('leave a document without them as it was', () {
      final document = resolving(_document(), namesOnDevice: false);

      expect(
        _outboundsOf(document)
            .where((outbound) => outbound.containsKey('targetStrategy')),
        isEmpty,
      );
      expect(readObject(document, 'dns'), isEmpty);
    });

    test('stay off where the server hands .onion to its Tor', () {
      final document = applyPolicyToXrayDocument(
        _document(),
        TrafficPolicy(),
        resolvers: const ['1.1.1.1'],
        onionThroughTor: true,
        namesOnDevice: true,
      );

      expect(strategyOf(document, XrayTags.proxy), isNull);
    });

    test('leave the ways past the tunnel resolving as before', () {
      final document = resolving(_document());

      for (final tag in [XrayTags.direct, XrayTags.block, XrayTags.dnsOut]) {
        expect(strategyOf(document, tag), isNull, reason: tag);
      }
    });

    test('leave the entry of a chain dialling the exit by its own name', () {
      final document = resolving(
        withChainedEntry(_entryDocument(), [_exitDocument()]),
      );

      expect(strategyOf(document, XrayTags.proxy), 'UseIPv4v6');
      expect(strategyOf(document, XrayTags.entry), isNull);
    });

    test('keep the strategy a document chose itself', () {
      final document = resolving(<String, Object?>{
        ..._document(),
        'outbounds': <Object?>[
          <String, Object?>{
            'protocol': 'vless',
            'settings': <String, Object?>{},
            'targetStrategy': 'ForceIPv6',
          },
        ],
      });

      expect(strategyOf(document, XrayTags.proxy), 'ForceIPv6');
    });

    test('are not asked of the system without a resolver of the session', () {
      final document = resolving(_document(), resolvers: const []);

      expect(
        _outboundsOf(document)
            .where((outbound) => outbound.containsKey('targetStrategy')),
        isEmpty,
      );
    });
  });

  group('a document chained through a second server', () {
    test('the exit goes first and dials through the entry', () {
      final outbounds = _outboundsOf(
        withChainedEntry(_entryDocument(), [_exitDocument()]),
      );

      expect(outbounds, hasLength(2));
      expect(outbounds.first['tag'], XrayTags.proxy);
      expect(
        readObject(outbounds.first, 'settings')['address'],
        '198.51.100.7',
      );
      expect(outbounds.last['tag'], XrayTags.entry);
      expect(readObject(outbounds.last, 'settings')['address'], _endpoint);
    });

    test('each server of a longer chain dials through the one before', () {
      final document = withChainedEntry(_entryDocument(), [
        _exitDocument(),
        _exitDocument(),
        _exitDocument(),
      ]);
      final outbounds = _outboundsOf(document);

      expect(
        [for (final outbound in outbounds) outbound['tag']],
        [XrayTags.proxy, 'entry~3', 'entry~2', XrayTags.entry],
      );
      expect(
        [
          for (final outbound in outbounds)
            readObject(
              readObject(outbound, 'streamSettings'),
              'sockopt',
            )['dialerProxy'],
        ],
        ['entry~3', 'entry~2', XrayTags.entry, null],
      );
      expect(
        _outboundsOf(withChainedEntry(document, [_exitDocument()])),
        _outboundsOf(withChainedEntry(_entryDocument(), [_exitDocument()])),
      );
    });

    /// The dialer, not `proxySettings`: xray-core refuses that since v26.9.8,
    /// and without a dialer REALITY silently never gets on.
    test('the exit is dialled through the entry and keeps its transport', () {
      final exit = _exitDocument();
      readObjectList(exit, 'outbounds').single['streamSettings'] = {
        'network': 'tcp',
        'security': 'reality',
        'sockopt': {'tcpFastOpen': true},
      };

      final proxy = _outboundsOf(withChainedEntry(_entryDocument(), [exit]))
          .first;

      expect(proxy.containsKey('proxySettings'), isFalse);
      expect(readObject(proxy, 'streamSettings'), {
        'network': 'tcp',
        'security': 'reality',
        'sockopt': {'tcpFastOpen': true, 'dialerProxy': XrayTags.entry},
      });
    });

    /// Android reads the session's counters off the zeroth outbound's tag.
    test('the policy and the counters leave the exit at zero', () {
      final document = withTrafficCounters(
        applyPolicyToXrayDocument(
          withChainedEntry(_entryDocument(), [_exitDocument()]),
          TrafficPolicy(
            rulesEnabled: true,
            rules: [_rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass)],
          ),
        ),
      );

      final outbounds = _outboundsOf(document);
      expect(outbounds.first['tag'], XrayTags.proxy);
      expect(outbounds[1]['tag'], XrayTags.entry);
      expect([
        for (final outbound in outbounds) outbound['tag'],
      ], containsAll(<String>[XrayTags.direct, XrayTags.block]));
    });

    test('chaining twice replaces the chain rather than growing it', () {
      final once = withChainedEntry(_entryDocument(), [_exitDocument()]);
      final twice = withChainedEntry(once, [_exitDocument()]);

      expect(_outboundsOf(twice), _outboundsOf(once));
    });

    test('chaining a document the policy is already on replaces it too', () {
      final applied = applyPolicyToXrayDocument(
        withChainedEntry(_entryDocument(), [_exitDocument()]),
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'xn--p1ai', RuleDirection.bypass)],
        ),
      );
      final again = withChainedEntry(applied, [_exitDocument()]);

      expect(
        [for (final outbound in _outboundsOf(again)) outbound['tag']],
        [XrayTags.proxy, XrayTags.entry, XrayTags.direct, XrayTags.block],
      );
    });

    test('the support check sees both outbounds', () {
      final exit = _exitDocument();
      readObjectList(exit, 'outbounds').single['protocol'] = 'shadowsocks2022';

      final document = withChainedEntry(_entryDocument(), [exit]);

      expect(unsupportedXrayFeature(document)?.feature, 'shadowsocks2022');
      expect(unsupportedXrayFeature(_entryDocument()), isNull);
    });

    test('an exit document with nothing to dial leaves the entry alone', () {
      final document = withChainedEntry(_entryDocument(), [
        <String, Object?>{},
      ]);

      expect(_outboundsOf(document), _outboundsOf(_entryDocument()));
    });
  });
}
