import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficRule _rule(
  String value, {
  RuleDirection direction = RuleDirection.tunnel,
  RuleKind kind = RuleKind.zone,
}) => TrafficRule(kind: kind, value: value, direction: direction);

RuleDirection? _directionOf(TrafficPolicy policy, String value) {
  for (final rule in policy.activeRules) {
    if (rule.value == value) return rule.direction;
  }
  return null;
}

void main() {
  group('a provider set under the rules of a device', () {
    test('a rule about the same thing stays the device\'s', () {
      final device = TrafficPolicy(rulesEnabled: true, rules: [_rule('ru')]);

      final merged = withProviderRules(device, [
        _rule('ru', direction: RuleDirection.bypass),
        _rule('example.com', direction: RuleDirection.bypass),
      ]);

      expect(_directionOf(merged, 'ru'), RuleDirection.tunnel);
      expect(_directionOf(merged, 'example.com'), RuleDirection.bypass);
    });

    test('a device block covers the names and networks under it', () {
      final device = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          _rule('example.com', direction: RuleDirection.block),
          _rule(
            '10.0.0.0/8',
            kind: RuleKind.ip,
            direction: RuleDirection.block,
          ),
        ],
      );
      final provider = [
        _rule('a.example.com', kind: RuleKind.domain),
        _rule('10.1.0.0/16', kind: RuleKind.ip),
        _rule('0.0.0.0/0', kind: RuleKind.ip),
        _rule('notexample.com'),
      ];

      expect(providerRulesSetAside(device, provider), {
        provider[0]: ProviderRuleSetAside.deviceBlock,
        provider[1]: ProviderRuleSetAside.deviceBlock,
      });
    });

    test('acts by its own switch with the device\'s rules off', () {
      final device = TrafficPolicy(
        rules: [_rule('ru', direction: RuleDirection.bypass)],
      );

      final merged = withProviderRules(device, [_rule('example.com')]);

      expect(merged.rulesEnabled, isTrue);
      expect(_directionOf(merged, 'ru'), isNull);
      expect(_directionOf(merged, 'example.com'), RuleDirection.tunnel);
      expect(merged.defaultDirection, device.defaultDirection);
    });

    test('does not wake a default switched off with the device\'s rules', () {
      final device = TrafficPolicy(defaultDirection: RuleDirection.bypass);

      final merged = withProviderRules(device, [_rule('example.com')]);
      expect(merged.defaultInForce, RuleDirection.tunnel);

      final acting = withProviderRules(device.copyWith(rulesEnabled: true), [
        _rule('example.com'),
      ]);
      expect(acting.defaultInForce, RuleDirection.bypass);
    });

    test('an empty set leaves the policy as it is', () {
      final device = TrafficPolicy();

      expect(identical(withProviderRules(device, const []), device), isTrue);
    });
  });

  group('a set over tables of its own', () {
    final declared = ProviderGeoTable(
      kind: RuleKind.geoip,
      url: Uri.parse('https://example.com/geoip.dat'),
      sha256: 'a' * 64,
    );
    final ru = _rule('ru', kind: RuleKind.geoip);
    final by = _rule('by', kind: RuleKind.geoip);
    final zone = _rule('example.com');

    test('names the held table on every rule of its kind', () {
      final set = ProviderRuleSet(
        rules: [ru, zone],
        tables: [declared],
      ).over([declared.held('b' * 64)]);

      expect(set.whole, isTrue);
      expect(set.rules.map((rule) => rule.table), ['b' * 64, null]);
    });

    test('a rule its table lacks does not act', () {
      final set = ProviderRuleSet(
        rules: [ru, by],
        tables: [declared],
      ).over([declared.held('b' * 64)], absent: {by});

      expect(ProviderRulesState(accepted: set).inForce, [ru]);
    });

    test('the same rules over another table are another version', () {
      final first = ProviderRuleSet(rules: [ru], tables: [declared]);
      final other = ProviderRuleSet(
        rules: [ru],
        tables: [
          ProviderGeoTable(
            kind: RuleKind.geoip,
            url: declared.url,
            sha256: 'c' * 64,
          ),
        ],
      );

      expect(first.sameRulesAs(other), isFalse);
      expect(first.sameRulesAs(first.over([declared.held('b' * 64)])), isTrue);
      expect(first.sameRulesAs(ProviderRuleSet(rules: [ru])), isFalse);
    });
  });

  test('a received version against the accepted one, by kind and value', () {
    final accepted = ProviderRuleSet(
      rules: [
        _rule('ru'),
        _rule('example.com', direction: RuleDirection.bypass),
      ],
    );
    final received = ProviderRuleSet(
      rules: [
        _rule('ru', direction: RuleDirection.bypass),
        _rule('example.org', direction: RuleDirection.block),
      ],
    );

    final diff = diffProviderRules(accepted, received);

    expect(diff.added, [_rule('example.org')]);
    expect(diff.removed, [_rule('example.com')]);
    expect(diff.redirected, [_rule('ru')]);
    expect(diff.previous[_rule('ru')], RuleDirection.tunnel);
    expect(
      received.sameRulesAs(
        ProviderRuleSet(rules: received.rules.reversed.toList()),
      ),
      isTrue,
    );
    expect(received.sameRulesAs(accepted), isFalse);
  });

  group('the order of a set', () {
    TrafficRule expression(
      String value, [
      RuleDirection direction = RuleDirection.bypass,
    ]) => TrafficRule(kind: RuleKind.regex, value: value, direction: direction);
    final cdn = expression('^cdn');
    final media = expression('^media');
    final example = expression(r'example\.com$', RuleDirection.block);
    ProviderRuleSet setOf(List<TrafficRule> rules) =>
        ProviderRuleSet(rules: rules);

    test('makes another one of expressions that part ways', () {
      final accepted = setOf([cdn, example]);
      final received = setOf([example, cdn]);

      expect(received.sameRulesAs(accepted), isFalse);
      expect(received.reordersFrom(accepted), isTrue);
    });

    test('is nothing between expressions of one direction', () {
      final accepted = setOf([cdn, media, example]);

      expect(setOf([media, cdn, example]).sameRulesAs(accepted), isTrue);
    });

    test('is told apart from the rules added and removed', () {
      final accepted = setOf([cdn, example]);

      expect(setOf([media, cdn, example]).reordersFrom(accepted), isFalse);
      expect(setOf([example]).reordersFrom(accepted), isFalse);
      expect(setOf([example, media, cdn]).reordersFrom(accepted), isTrue);
    });
  });

  group('the sets a session on a server is under', () {
    final states = {
      const ServerRuleSet('a').key: ProviderRulesState(
        accepted: ProviderRuleSet(rules: [_rule('example.ru')]),
      ),
      'group': ProviderRulesState(
        accepted: ProviderRuleSet(rules: [_rule('example.com')]),
      ),
    };

    test("are its server's before its subscription's", () {
      expect(
        ruleSetsInForce(
          states,
          serverId: 'a',
          groupId: 'group',
        ).map((rule) => rule.value),
        ['example.ru', 'example.com'],
      );
    });

    test("are none of another server's", () {
      expect(ruleSetsInForce(states, serverId: 'b'), isEmpty);
    });

    test('are kept apart from a group of the same name', () {
      expect(const ServerRuleSet('group').key, isNot('group'));
    });

    test('that cannot be read refuse a server whose own or group set is '
        'marked on', () {
      for (final marked in [
        {const ServerRuleSet('a').key},
        {'group'},
      ]) {
        expect(
          ruleSetsOfSession(
            null,
            marked: marked,
            serverId: 'a',
            groupId: 'group',
          ),
          isA<Failure<List<TrafficRule>>>().having(
            (refusal) => refusal.failure,
            'failure',
            const ConfigFailure(
              ConfigFailureReason.providerRulesUnreadable,
              detail: 'a',
            ),
          ),
        );
      }
    });

    test('that cannot be read raise any other server without sets', () {
      expect(
        ruleSetsOfSession(
          null,
          marked: {'other'},
          serverId: 'a',
          groupId: 'group',
        ),
        isA<Success<List<TrafficRule>>>().having(
          (rules) => rules.value,
          'rules',
          isEmpty,
        ),
      );
    });

    test('that were read act whatever is marked', () {
      expect(
        ruleSetsOfSession(
          states,
          marked: const {},
          serverId: 'a',
          groupId: 'group',
        ),
        isA<Success<List<TrafficRule>>>().having(
          (rules) => rules.value.map((rule) => rule.value),
          'rules',
          ['example.ru', 'example.com'],
        ),
      );
    });
  });

  test('a set is marked on only accepted and switched on', () {
    final accepted = ProviderRuleSet(rules: [_rule('example.com')]);

    expect(
      ownersWithSetOn({
        'on': ProviderRulesState(accepted: accepted),
        'off': ProviderRulesState(accepted: accepted, enabled: false),
        'waiting': ProviderRulesState(received: accepted),
      }),
      {'on'},
    );
  });

  group('a version refused for its table', () {
    final at = DateTime.utc(2026, 12, 17);
    final state = ProviderRulesState(
      refusal: const ProviderRulesRefusal(
        ProviderRulesRefusalReason.tableMismatch,
      ),
      refused: (version: 'one', at: at),
    );

    test('is held back for a week, another one is not', () {
      const almost = Duration(days: 6, hours: 23);

      expect(state.holdsBack('one', at.add(almost)), isTrue);
      expect(state.holdsBack('two', at.add(almost)), isFalse);
      expect(state.holdsBack('one', at.add(refusedRuleSetHolds)), isFalse);
    });

    test('is forgotten with the reason it was refused for', () {
      const other = ProviderRulesRefusal(ProviderRulesRefusalReason.unreadable);

      expect(state.copyWith(enabled: false).refused, state.refused);
      expect(state.copyWith(refusal: other).refused, isNull);
      expect(state.copyWith(clearRefusal: true).refused, isNull);
    });
  });
}
