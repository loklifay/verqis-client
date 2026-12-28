import 'dart:convert';

import 'package:verqis_client/data/subscription/provider_rules_codec.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

String _set(List<Map<String, Object?>> rules, {Map<String, Object?>? extra}) =>
    jsonEncode({'version': 1, 'rules': rules, ...?extra});

Map<String, Object?> _entry(String kind, String value, String direction) => {
  'kind': kind,
  'value': value,
  'direction': direction,
};

String _happ(Map<String, Object?> profile) =>
    'happ://routing/add/${base64Encode(utf8.encode(jsonEncode(profile)))}';

void main() {
  group('the set format', () {
    test('reads its rules into canonical values', () {
      final read = parseProviderRuleSet(
        _set([
          _entry('zone', 'Example.COM', 'bypass'),
          _entry('ip', '10.1.2.3/16', 'block'),
          _entry('geoip', 'RU', 'bypass'),
        ]),
      );

      expect(read.refusal, isNull);
      expect(read.set?.rules.map((rule) => (rule.value, rule.direction)), [
        ('example.com', RuleDirection.bypass),
        ('10.1.0.0/16', RuleDirection.block),
        ('ru', RuleDirection.bypass),
      ]);
    });

    test('refuses the whole set over one rule it cannot say', () {
      expect(
        parseProviderRuleSet(_set([_entry('keyword', 'ads', 'block')])).refusal,
        const ProviderRulesRefusal(
          ProviderRulesRefusalReason.badRule,
          value: 'ads',
        ),
      );
      expect(
        parseProviderRuleSet(_set([_entry('zone', 'example.com', 'bypassDpi')]))
            .refusal
            ?.reason,
        ProviderRulesRefusalReason.dpiDirection,
      );
      expect(
        parseProviderRuleSet(_set([_entry('regex', r'\Aads', 'block')]))
            .refusal
            ?.reason,
        ProviderRulesRefusalReason.badRule,
      );
    });

    test('a large set read apart from the interface reads the same', () async {
      final body = _set([
        for (var index = 0; index < 400; index++)
          _entry('zone', 'Node$index.example.org', 'bypass'),
      ]);
      final refused = _set([
        for (var index = 0; index < 400; index++)
          _entry('zone', 'node$index.example.org', 'bypass'),
        _entry('keyword', 'ads', 'block'),
      ]);

      final apart = await parseProviderRuleSetApart(body);

      expect(apart.set?.rules, parseProviderRuleSet(body).set?.rules);
      expect(apart.set?.rules.first.value, 'node0.example.org');
      expect(
        (await parseProviderRuleSetApart(refused)).refusal,
        parseProviderRuleSet(refused).refusal,
      );
    });

    test('a core document or another version is not a set', () {
      expect(
        parseProviderRuleSet(jsonEncode({'outbounds': <Object?>[]})).refusal,
        const ProviderRulesRefusal(ProviderRulesRefusalReason.foreignFormat),
      );
      expect(
        parseProviderRuleSet(jsonEncode({'version': 2, 'rules': <Object?>[]}))
            .refusal,
        const ProviderRulesRefusal(
          ProviderRulesRefusalReason.unsupportedVersion,
        ),
      );
      expect(
        parseProviderRuleSet('not json').refusal,
        const ProviderRulesRefusal(ProviderRulesRefusalReason.unreadable),
      );
    });

    test('reads the tables it brings', () {
      final read = parseProviderRuleSet(
        _set(
          [_entry('geoip', 'ru', 'bypass')],
          extra: {
            'geo': [
              {
                'set': 'geoip',
                'url': 'https://example.com/geoip.dat',
                'sha256': 'A' * 64,
              },
            ],
          },
        ),
      );

      expect(read.set?.ignored, isEmpty);
      expect(read.set?.tables, [
        ProviderGeoTable(
          kind: RuleKind.geoip,
          url: Uri.parse('https://example.com/geoip.dat'),
          sha256: 'a' * 64,
        ),
      ]);
      expect(read.set?.whole, isFalse);
    });

    test('refuses the whole set over one table it cannot take', () {
      ProviderRulesRefusal? refusalOf(Object geo) =>
          parseProviderRuleSet(_set([], extra: {'geo': geo})).refusal;
      Map<String, Object?> table(String set, String url, String sha256) => {
        'set': set,
        'url': url,
        'sha256': sha256,
      };
      final good = table('geoip', 'https://example.com/geoip.dat', 'a' * 64);

      expect(
        refusalOf([table('geoip', 'http://example.com/geoip.dat', 'a' * 64)]),
        const ProviderRulesRefusal(
          ProviderRulesRefusalReason.badTable,
          value: 'geoip',
        ),
      );
      expect(
        refusalOf([table('geoip', 'https://example.com/geoip.dat', 'a1')]),
        const ProviderRulesRefusal(
          ProviderRulesRefusalReason.badTable,
          value: 'geoip',
        ),
      );
      expect(
        refusalOf([table('asn', 'https://example.com/asn.dat', 'a' * 64)])
            ?.reason,
        ProviderRulesRefusalReason.badTable,
      );
      expect(
        refusalOf([good, good])?.reason,
        ProviderRulesRefusalReason.badTable,
      );
      expect(refusalOf(good)?.reason, ProviderRulesRefusalReason.badTable);
    });
  });

  group('a Happ routing profile', () {
    test('takes its lists in the syntax of the core', () {
      final read = parseHappRouting(
        _happ({
          'ProxySites': ['domain:example.com', 'full:www.example.org'],
          'DirectSites': ['geosite:category-ru', 'yandex'],
          'DirectIp': ['geoip:ru', '192.168.0.0/16'],
          'BlockSites': ['regexp:^ads\\.'],
        }),
      );

      expect(
        read.set?.rules.map((rule) => (rule.kind, rule.value, rule.direction)),
        [
          (RuleKind.zone, 'example.com', RuleDirection.tunnel),
          (RuleKind.domain, 'www.example.org', RuleDirection.tunnel),
          (RuleKind.geosite, 'category-ru', RuleDirection.bypass),
          (RuleKind.regex, 'yandex', RuleDirection.bypass),
          (RuleKind.geoip, 'ru', RuleDirection.bypass),
          (RuleKind.ip, '192.168.0.0/16', RuleDirection.bypass),
          (RuleKind.regex, r'^ads\.', RuleDirection.block),
        ],
      );
    });

    test('names what it carries besides the rules', () {
      final read = parseHappRouting(
        _happ({
          'RemoteDNSType': 'DoH',
          'DomainStrategy': 'IPIfNonMatch',
          'Geoipurl': 'https://example.com/geoip.dat',
          'DirectIp': ['10.0.0.0/8'],
        }),
      );

      expect(read.set?.ignored, {
        ProviderRulesIgnored.dns,
        ProviderRulesIgnored.engineSettings,
        ProviderRulesIgnored.geoTables,
      });
    });

    test('a file of the core or a negated country refuses it', () {
      expect(
        parseHappRouting(
          _happ({
            'DirectSites': ['ext:custom.dat:ads'],
          }),
        ).refusal,
        const ProviderRulesRefusal(
          ProviderRulesRefusalReason.badRule,
          value: 'ext:custom.dat:ads',
        ),
      );
      expect(
        parseHappRouting(
          _happ({
            'ProxyIp': ['geoip:!ru'],
          }),
        ).refusal?.reason,
        ProviderRulesRefusalReason.badRule,
      );
    });

    test('a withdrawn profile is an empty version', () {
      expect(parseHappRouting(happRoutingOff).set?.rules, isEmpty);
    });

    test(
      'a large profile read apart from the interface reads the same',
      () async {
        final link = _happ({
          'DirectSites': [
            for (var index = 0; index < 400; index++)
              'domain:node$index.example.org',
          ],
          'RemoteDNSType': 'DoH',
        });

        final apart = await parseHappRoutingApart(link);
        final here = parseHappRouting(link);

        expect(apart.set?.rules, here.set?.rules);
        expect(apart.set?.ignored, {ProviderRulesIgnored.dns});
      },
    );
  });

  test('the version refused for its table comes back with the reason', () {
    final state = ProviderRulesState(
      refusal: const ProviderRulesRefusal(
        ProviderRulesRefusalReason.tableMismatch,
        value: 'geoip',
      ),
      refused: (version: 'a' * 64, at: DateTime.utc(2026, 12, 17)),
    );

    final back = decodeProviderRulesState(
      received: encodeReceivedProviderRules(state),
    );

    expect(back.refusal, state.refusal);
    expect(back.refused, state.refused);
  });

  test('the stored halves come back as they went', () {
    const accepted = ProviderRuleSet(
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'example.com',
          direction: RuleDirection.bypass,
        ),
      ],
      ignored: {ProviderRulesIgnored.dns},
    );
    const state = ProviderRulesState(
      accepted: accepted,
      enabled: false,
      received: ProviderRuleSet(rules: []),
      declined: true,
      refusal: ProviderRulesRefusal(
        ProviderRulesRefusalReason.badRule,
        value: 'ext:a',
      ),
    );

    final back = decodeProviderRulesState(
      accepted: encodeAcceptedProviderRules(state),
      received: encodeReceivedProviderRules(state),
    );

    expect(back.accepted?.sameRulesAs(accepted), isTrue);
    expect(back.accepted?.ignored, {ProviderRulesIgnored.dns});
    expect(back.enabled, isFalse);
    expect(back.received?.rules, isEmpty);
    expect(back.declined, isTrue);
    expect(back.refusal, state.refusal);
    expect(encodeAcceptedProviderRules(state), isNot(contains('received')));
  });

  test('a stored set keeps its tables and what they lack', () {
    const ru = TrafficRule(
      kind: RuleKind.geoip,
      value: 'ru',
      direction: RuleDirection.bypass,
    );
    const by = TrafficRule(
      kind: RuleKind.geoip,
      value: 'by',
      direction: RuleDirection.bypass,
    );
    final accepted =
        ProviderRuleSet(
          rules: const [ru, by],
          tables: [
            ProviderGeoTable(
              kind: RuleKind.geoip,
              url: Uri.parse('https://example.com/geoip.dat'),
              sha256: 'a' * 64,
            ),
          ],
        ).over(
          [
            ProviderGeoTable(
              kind: RuleKind.geoip,
              url: Uri.parse('https://example.com/geoip.dat'),
              sha256: 'a' * 64,
              digest: 'b' * 64,
            ),
          ],
          absent: {by},
        );

    final back = decodeProviderRulesState(
      accepted: encodeAcceptedProviderRules(
        ProviderRulesState(accepted: accepted),
      ),
    ).accepted;

    expect(back?.tables, accepted.tables);
    expect(back?.absent, {by});
    expect(back?.rules.map((rule) => rule.table), ['b' * 64, 'b' * 64]);
  });

  test('a stored set that lost the digest of a table is dropped', () {
    final stored = encodeAcceptedProviderRules(
      ProviderRulesState(
        accepted: ProviderRuleSet(
          rules: const [],
          tables: [
            ProviderGeoTable(
              kind: RuleKind.geoip,
              url: Uri.parse('https://example.com/geoip.dat'),
              sha256: 'a' * 64,
            ),
          ],
        ),
      ),
    );

    expect(decodeProviderRulesState(accepted: stored).accepted, isNull);
  });
}
