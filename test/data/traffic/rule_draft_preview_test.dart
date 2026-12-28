import 'package:verqis_client/data/traffic/rule_draft_preview.dart';
import 'package:verqis_client/domain/traffic/rule_draft.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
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

RuleDraftPreview _preview(
  TrafficPolicy before,
  RuleEdit edit, {
  List<String> favorites = const [],
  Map<String, Set<String>>? countries = const {},
  bool resolverRulesAct = false,
}) => previewRuleDraft(
  before: before,
  after: edit.applyTo(before),
  edit: edit,
  favorites: favorites,
  countries: countries,
  resolverRulesAct: resolverRulesAct,
);

void main() {
  const work = RuleGroup(id: 'work', name: 'Work');
  final before = TrafficPolicy(
    rulesEnabled: true,
    groups: const [work],
    rules: [
      _rule('example.ru', direction: RuleDirection.bypass),
      _rule('198.51.100.0/24', kind: RuleKind.ip, groupId: work.id),
      _rule('example.org', direction: RuleDirection.block, enabled: false),
    ],
  );

  test('a zone of a local resolver goes past the tunnel until the edit sends '
      'it elsewhere', () {
    final (:favorite, before: was, :after) = _preview(
      before.copyWith(
        resolverRules: const [
          ResolverRule(
            kind: RuleKind.zone,
            value: 'corp.example',
            resolver: '10.0.0.53',
          ),
        ],
      ),
      RuleImport([_rule('corp.example')], replace: false),
      favorites: ['git.corp.example'],
      resolverRulesAct: true,
    ).favorites.single;

    expect(favorite, 'git.corp.example');
    expect(was.direction, RuleDirection.bypass);
    expect(after.direction, RuleDirection.tunnel);
  });

  group('an import with zones and networks that cross the rules', () {
    final edit = RuleImport(
      [
        _rule('shop.example.ru'),
        _rule('example.ru'),
        _rule('example.org', direction: RuleDirection.block),
        _rule(
          '198.51.0.0/16',
          kind: RuleKind.ip,
          direction: RuleDirection.bypass,
        ),
      ],
      replace: false,
      into: const RuleGroup(id: 'import', name: 'Import'),
    );

    test('decides each favorite before and after by the rule that wins', () {
      final preview = _preview(
        before,
        edit,
        favorites: ['www.shop.example.ru', 'www.example.ru', '198.51.7.7'],
      );

      final [shop, kept, address] = preview.favorites;
      expect(shop.before.rule?.value, 'example.ru');
      expect(shop.after.rule?.value, 'shop.example.ru');
      expect(shop.after.direction, RuleDirection.tunnel);
      expect(kept.before.sameAs(kept.after), isTrue);
      expect(address.before.rule, isNull);
      expect(address.after.direction, RuleDirection.bypass);
    });

    test('names what stays as it was rather than as it came', () {
      final preview = _preview(before, edit);

      expect(
        preview.overlaps.map(
          (overlap) => (overlap.incoming.value, overlap.existing.enabled),
        ),
        [('example.ru', true), ('example.org', false)],
      );
      expect(preview.diff.added.map((rule) => rule.value), [
        'shop.example.ru',
        '198.51.0.0/16',
      ]);
      expect(preview.diff.removed, isEmpty);
    });
  });

  test('a redirection tells the rules that act from those that are off', () {
    final policy = before.copyWith(groups: [work.copyWith(enabled: false)]);
    final preview = _preview(
      policy,
      RuleRedirect(policy.rules.toSet(), RuleDirection.block),
    );

    expect(preview.diff.redirected.map((rule) => rule.value), ['example.ru']);
    expect(preview.dormant.map((entry) => (entry.rule.value, entry.was)), [
      ('198.51.100.0/24', RuleDirection.tunnel),
    ]);
    expect(preview.overlaps, isEmpty);
  });

  test('a category removed counts as its rules taken away', () {
    final preview = _preview(
      before,
      const GroupRemoval('work'),
      favorites: ['198.51.100.7'],
    );

    expect(preview.diff.removed.map((rule) => rule.value), ['198.51.100.0/24']);
    expect(preview.favorites.single.before.rule?.kind, RuleKind.ip);
    expect(preview.favorites.single.after.rule, isNull);
  });

  test('a category switched off decides no favorite', () {
    final preview = _preview(
      before.copyWith(groups: [work.copyWith(enabled: false)]),
      const GroupRemoval('work'),
      favorites: ['198.51.100.7'],
    );

    expect(preview.favorites.single.before.rule, isNull);
    expect(preview.diff.isEmpty, isTrue);
  });

  group('what the draft cannot tell', () {
    final withSets = before.copyWith(
      rules: [
        ...before.rules,
        _rule('ru', kind: RuleKind.geoip, direction: RuleDirection.bypass),
        _rule('google', kind: RuleKind.geosite),
      ],
    );
    const edit = GroupRemoval('work');

    test('a country is unchecked without a table, and decides with one', () {
      final blind = _preview(
        withSets,
        edit,
        favorites: ['203.0.113.7'],
        countries: null,
      );
      final seen = _preview(
        withSets,
        edit,
        favorites: ['203.0.113.7'],
        countries: {
          '203.0.113.7': {'ru'},
        },
      );

      expect(blind.favorites.single.after.unchecked, DraftUnchecked.country);
      expect(seen.favorites.single.after.rule?.value, 'ru');
      expect(seen.favorites.single.after.direction, RuleDirection.bypass);
    });

    test('a name no rule decides may still be in a category', () {
      final preview = _preview(withSets, edit, favorites: ['mail.example.net']);

      expect(
        preview.favorites.single.after.unchecked,
        DraftUnchecked.categories,
      );
      expect(
        _preview(
          withSets,
          edit,
          favorites: ['www.example.ru'],
        ).favorites.single.after.unchecked,
        isNull,
      );
    });

    test('a list not read here may hold the name', () {
      final preview = _preview(
        before.copyWith(
          rules: [
            ...before.rules,
            _rule('a' * 64, kind: RuleKind.list),
          ],
        ),
        edit,
        favorites: ['www.example.ru', '203.0.113.7'],
      );

      final [name, address] = preview.favorites;
      expect(name.after.rule?.value, 'example.ru');
      expect(name.after.unchecked, DraftUnchecked.categories);
      expect(address.after.unchecked, isNull);
    });

    test('only the device\'s own countries in force are looked up', () {
      expect(draftCountryCodes(withSets, edit.applyTo(withSets)), {'ru'});
    });
  });
}
