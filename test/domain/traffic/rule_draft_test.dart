import 'package:verqis_client/domain/traffic/rule_draft.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy_edits.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficRule _rule(
  String value, {
  RuleDirection direction = RuleDirection.tunnel,
  RuleKind kind = RuleKind.zone,
  String? groupId,
  bool enabled = true,
}) => TrafficRule(
  kind: kind,
  value: value,
  direction: direction,
  groupId: groupId,
  enabled: enabled,
);

void main() {
  const work = RuleGroup(id: 'work', name: 'Work');
  final policy = TrafficPolicy(
    rulesEnabled: true,
    groups: const [work],
    rules: [
      _rule('example.ru', direction: RuleDirection.bypass, groupId: work.id),
      _rule('example.com'),
    ],
  );

  group('an import', () {
    const into = RuleGroup(id: 'import', name: 'Import');

    test('keeps a rule already there as it was, and files the rest', () {
      final imported = RuleImport(
        [_rule('example.ru'), _rule('example.org')],
        replace: false,
        into: into,
      ).applyTo(policy);

      final kept = imported.rules.firstWhere(
        (rule) => rule.value == 'example.ru',
      );
      expect(kept.direction, RuleDirection.bypass);
      expect(kept.groupId, work.id);
      expect(imported.rulesOf(into.id), [_rule('example.org')]);
      expect(imported.rules.map((rule) => rule.value), [
        'example.ru',
        'example.com',
        'example.org',
      ]);
    });

    test('that brings nothing new leaves no empty category behind', () {
      final imported = RuleImport(
        [_rule('example.com')],
        replace: false,
        into: into,
      ).applyTo(policy);

      expect(imported.groups, [work]);
    });

    test('replacing drops the rules but keeps the categories', () {
      final imported = RuleImport(
        [_rule('example.org')],
        replace: true,
        into: into,
      ).applyTo(policy);

      expect(imported.rules.map((rule) => rule.value), ['example.org']);
      expect(imported.groups, [work, into]);
    });
  });

  group('a redirection', () {
    test('sends only the rules picked, each in its place, category and '
        'switch', () {
      final selected = TrafficRule(
        kind: RuleKind.zone,
        value: 'example.net',
        direction: RuleDirection.tunnel,
        enabled: false,
        groupId: work.id,
        selectorId: 'fast',
        flow: FlowCondition.of(network: RuleNetwork.udp),
      );
      final edited = RuleRedirect(
        {selected, _rule('example.gone')},
        RuleDirection.block,
      ).applyTo(policy.copyWith(rules: [selected, ...policy.rules]));

      final sent = edited.rules.first;
      expect(sent.direction, RuleDirection.block);
      expect(sent.enabled, isFalse);
      expect(sent.groupId, work.id);
      expect(sent.flow, selected.flow);
      expect(sent.selectorId, isNull);
      expect(
        edited.rules.skip(1).map((rule) => rule.direction),
        policy.rules.map((rule) => rule.direction),
      );
      expect(edited.rules, hasLength(3));
    });

    test('into the tunnel keeps the selector of a rule', () {
      final selected = _rule('example.net').copyWith(selectorId: 'fast');
      final edited = RuleRedirect({
        selected,
      }, RuleDirection.tunnel).applyTo(TrafficPolicy(rules: [selected]));

      expect(edited.rules.single.selectorId, 'fast');
    });
  });

  group('a category', () {
    test('removed takes its rules along', () {
      final removed = const GroupRemoval('work').applyTo(policy);

      expect(removed.groups, isEmpty);
      expect(removed.rules.map((rule) => rule.value), ['example.com']);
    });
  });

  group('a favorite', () {
    test('is a name in punycode or an address in its own spelling', () {
      expect(normalizeFavorite(' Пример.РФ '), 'xn--e1afmkfd.xn--p1ai');
      expect(normalizeFavorite('https://example.com/path'), 'example.com');
      expect(normalizeFavorite('2001:DB8::1'), '2001:db8::1');
      expect(normalizeFavorite('198.51.100.7'), '198.51.100.7');
      expect(normalizeFavorite('not a name'), isNull);
      expect(normalizeFavorite('*.Пример.РФ'), '*.xn--e1afmkfd.xn--p1ai');
      expect(normalizeFavorite('*.'), isNull);
    });

    test('is kept once, and no more than the limit are kept', () {
      final many = [
        'example.com',
        'EXAMPLE.com',
        for (var index = 0; index < favoritesLimit + 5; index++)
          'site$index.example',
      ];

      final accepted = acceptedFavorites(many);

      expect(accepted, hasLength(favoritesLimit));
      expect(accepted.where((entry) => entry == 'example.com'), hasLength(1));
    });

    test('takes its control route with it', () {
      final policy = TrafficPolicy(favorites: ['example.com'])
          .withControlRoute('example.com', RuleDirection.bypass)
          .withControlRoute('example.org', RuleDirection.tunnel);

      expect(policy.favorites, ['example.com', 'example.org']);
      expect(policy.withFavorites(['example.org']).controlRoutes, {
        'example.org': RuleDirection.tunnel,
      });
      final freed = policy.withControlRoute('example.com', null);
      expect(freed.favorites, policy.favorites);
      expect(freed.controlRoutes.keys, ['example.org']);
    });

    test('past the limit is not taken with a control route either', () {
      final full = TrafficPolicy(
        favorites: [
          for (var index = 0; index < favoritesLimit; index++)
            'site$index.example',
        ],
      );

      expect(
        full.withControlRoute('example.com', RuleDirection.bypass),
        same(full),
      );
    });
  });
}
