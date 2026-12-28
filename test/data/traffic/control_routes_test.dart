import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/control_routes.dart';
import 'package:verqis_client/data/traffic/source_lists.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';

import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy_edits.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

const RuleGroup _lists = RuleGroup(
  id: 'lists',
  name: 'Lists',
  source: RuleSource(
    url: 'https://example.org/list.txt',
    direction: RuleDirection.bypass,
  ),
);

TrafficRule _rule(
  String value, {
  RuleDirection direction = RuleDirection.tunnel,
  RuleKind kind = RuleKind.zone,
  String? groupId,
  FlowCondition? flow,
}) => TrafficRule(
  kind: kind,
  value: value,
  direction: direction,
  groupId: groupId,
  flow: flow,
);

/// What a fetch of the category brought, in its files.
SourceLists _fetched({
  List<String> names = const [],
  List<String> zones = const [],
  List<TrafficRule> inline = const [],
}) => splitSourceRules([
  for (final name in names)
    _rule(name, kind: RuleKind.domain, direction: RuleDirection.bypass),
  for (final zone in zones) _rule(zone, direction: RuleDirection.bypass),
  ...inline,
], RuleDirection.bypass);

/// The one control name of [policy] once the category held [held] and [arriving]
/// is to replace it.
Future<ControlCheck> _check(
  TrafficPolicy policy,
  SourceLists arriving, {
  SourceLists? held,
  bool filesKept = true,
}) async {
  final files = {
    for (final lists in [arriving, ?held])
      for (final (direction: _, :write) in lists.lists)
        write.description.digest: write.file,
  };
  final filled = policy.copyWith(groups: const [_lists]);
  final before = held == null
      ? filled
      : ruleListSetOf(held).takenBy(filled, _lists.id);
  final set = ruleListSetOf(arriving);
  final (:checks, setDigest: _) = await checkControlRoutes(
    controlledByUpdate(controlledPolicies(before, null), _lists.id, set),
    (digest) async => filesKept ? files[digest] : null,
    set: set,
  );
  return checks.single;
}

void main() {
  TrafficPolicy policy({
    List<TrafficRule> rules = const [],
    Map<String, RuleDirection> routes = const {
      'portal.example.org': RuleDirection.tunnel,
    },
    RuleDirection otherwise = RuleDirection.tunnel,
  }) => TrafficPolicy(
    rulesEnabled: true,
    defaultDirection: otherwise,
    rules: rules,
    favorites: routes.keys.toList(),
    controlRoutes: routes,
  );

  group('a name a list update turns', () {
    test('an exact name of the list beats the zone written by hand', () async {
      final check = await _check(
        policy(rules: [_rule('example.org')]),
        _fetched(names: ['portal.example.org']),
        held: _fetched(names: ['other.example']),
      );

      expect(check.turned, isTrue);
      expect(check.before.way, RuleDirection.tunnel);
      expect(check.before.rule?.value, 'example.org');
      expect(check.after.way, RuleDirection.bypass);
      expect(check.after.entry, (value: 'portal.example.org', zone: false));
    });

    test('the same name written by hand keeps it', () async {
      final check = await _check(
        policy(rules: [_rule('portal.example.org', kind: RuleKind.domain)]),
        _fetched(names: ['portal.example.org']),
      );

      expect(check.turned, isFalse);
      expect(check.after.way, RuleDirection.tunnel);
    });

    test('an exception of the list keeps the direction it names', () async {
      final check = await _check(
        policy(),
        _fetched(
          zones: ['example.org'],
          inline: [_rule('portal.example.org', kind: RuleKind.domain)],
        ),
      );

      expect(check.turned, isFalse);
    });

    test('a name gone from the list falls to the default', () async {
      final check = await _check(
        policy(routes: const {'bank.example': RuleDirection.bypass}),
        _fetched(names: ['other.example']),
        held: _fetched(names: ['bank.example']),
      );

      expect(check.turned, isTrue);
      expect(check.after.way, RuleDirection.tunnel);
      expect(check.after.rule, isNull);
    });

    test('an address is turned by a network of the list', () async {
      final check = await _check(
        policy(routes: const {'198.51.100.7': RuleDirection.tunnel}),
        _fetched(
          inline: [
            _rule(
              '198.51.100.0/24',
              kind: RuleKind.ip,
              direction: RuleDirection.bypass,
            ),
          ],
        ),
      );

      expect(check.turned, isTrue);
    });

    test('the DPI bypass is a way past the tunnel as any other', () async {
      final check = await _check(
        policy(
          rules: [_rule('example.org', direction: RuleDirection.bypassDpi)],
          routes: const {'portal.example.org': RuleDirection.bypass},
        ),
        _fetched(names: ['portal.example.org']),
      );

      expect(check.before.way, RuleDirection.bypass);
      expect(check.turned, isFalse);
    });

    test('one that strayed before the update is not its doing', () async {
      final check = await _check(
        policy(rules: [_rule('example.org', direction: RuleDirection.block)]),
        _fetched(names: ['portal.example.org']),
      );

      expect(check.before.way, RuleDirection.block);
      expect(check.after.way, RuleDirection.bypass);
      expect(check.turned, isFalse);
    });
  });

  group('what the rules alone do not settle', () {
    Future<void> unsettled(TrafficPolicy policy) async {
      final check = await _check(
        policy,
        _fetched(names: ['other.example']),
        held: _fetched(names: ['bank.example']),
      );
      expect(check.before.way, RuleDirection.bypass);
      expect(check.after.way, isNull);
      expect(check.turned, isFalse);
    }

    const bank = {'bank.example': RuleDirection.bypass};

    test(
      'a country may hold the address behind the name',
      () => unsettled(
        policy(
          routes: bank,
          rules: [_rule('ru', kind: RuleKind.geoip)],
        ),
      ),
    );

    test(
      'a category may hold the name',
      () => unsettled(
        policy(
          routes: bank,
          rules: [_rule('category-ru', kind: RuleKind.geosite)],
        ),
      ),
    );

    test(
      'a rule for some flows leaves the others',
      () => unsettled(
        policy(
          routes: bank,
          rules: [
            _rule('example', flow: FlowCondition.of(network: RuleNetwork.udp)),
          ],
        ),
      ),
    );

    test(
      'a resolver rule acts on some engines only',
      () => unsettled(
        policy(routes: bank).copyWith(
          resolverRules: const [
            ResolverRule(
              kind: RuleKind.zone,
              value: 'example',
              resolver: '10.0.0.53',
            ),
          ],
        ),
      ),
    );

    test('a list that does not read may hold the name', () async {
      final check = await _check(
        policy(rules: [_rule('example.org')]),
        _fetched(names: ['portal.example.org']),
        filesKept: false,
      );

      expect(check.after.way, isNull);
      expect(check.turned, isFalse);
    });

    test('a condition on a wider zone leaves an exact name alone', () async {
      final check = await _check(
        policy(
          rules: [
            _rule(
              'example.org',
              flow: FlowCondition.of(network: RuleNetwork.udp),
            ),
          ],
        ),
        _fetched(names: ['portal.example.org']),
      );

      expect(check.after.way, RuleDirection.bypass);
    });
  });

  group('a control zone', () {
    const routes = {'*.example.org': RuleDirection.tunnel};

    test('is turned whole by a zone of the list', () async {
      final check = await _check(
        policy(routes: routes),
        _fetched(zones: ['example.org']),
      );

      expect(check.turned, isTrue);
      expect(check.stray, isNull);
      expect(check.after.entry, (value: 'example.org', zone: true));
    });

    test('is turned in part by a new name inside it', () async {
      final check = await _check(
        policy(routes: routes, rules: [_rule('example.org')]),
        _fetched(names: ['cdn.example.org', 'portal.example.org']),
        held: _fetched(names: ['cdn.example.org']),
      );

      expect(check.turned, isTrue);
      expect(check.stray, 'portal.example.org');
    });

    test('keeps the exceptions it already had', () async {
      final check = await _check(
        policy(routes: routes, rules: [_rule('example.org')]),
        _fetched(names: ['cdn.example.org', 'other.example']),
        held: _fetched(names: ['cdn.example.org']),
      );

      expect(check.turned, isFalse);
    });

    test('is not turned by a name a rule of one’s own holds', () async {
      final check = await _check(
        policy(
          routes: routes,
          rules: [
            _rule('example.org'),
            _rule('portal.example.org', kind: RuleKind.domain),
          ],
        ),
        _fetched(names: ['portal.example.org']),
      );

      expect(check.turned, isFalse);
    });
  });

  test('rules that name no control names answer for those of the rules '
      'before', () async {
    final before = policy(
      rules: [
        _rule(
          '198.51.100.0/24',
          kind: RuleKind.ip,
          direction: RuleDirection.bypass,
        ),
      ],
      routes: const {'198.51.100.7': RuleDirection.bypass},
    );
    Future<ControlCheck> checked(TrafficPolicy after) async {
      final (:checks, setDigest: _) = await checkControlRoutes([
        ControlledRules.of(null, before: before, after: after),
      ], (_) async => null);
      return checks.single;
    }

    final kept = await checked(before.copyWith(controlRoutes: const {}));
    final gone = await checked(
      before.copyWith(rules: const [], controlRoutes: const {}),
    );

    expect(kept.turned, isFalse);
    expect(kept.after.way, RuleDirection.bypass);
    expect(gone.turned, isTrue);
  });

  test('each profile with rules of its own is checked by its own names', () {
    final standard = policy(
      routes: const {'bank.example': RuleDirection.bypass},
    );
    final own = policy(rules: [_rule('example.org')]).session;
    final policies = controlledPolicies(
      standard,
      SettingsProfiles(
        profiles: [
          SettingsProfile(id: 'work', name: 'Work', rules: own.rules),
          const SettingsProfile(id: 'home', name: 'Home'),
        ],
      ),
    );

    expect(policies.map((entry) => entry.profileId), [null, 'work']);
    expect(policies.last.policy.controlRoutes.keys, ['portal.example.org']);
  });

  test('the rule that keeps a turned name wins over the update', () async {
    final before = policy(rules: [_rule('example.org')]);
    final arriving = _fetched(names: ['portal.example.org']);
    final check = await _check(before, arriving);

    final rule = ruleKeeping(check);
    expect(rule?.kind, RuleKind.domain);
    expect(rule?.value, 'portal.example.org');
    expect(
      (await _check(before.withRule(rule ?? _rule('')), arriving)).turned,
      isFalse,
    );
  });

  test('a review counts what comes and what goes', () async {
    final current = _fetched(names: ['a.example', 'b.example']);
    final arriving = _fetched(
      names: ['b.example', 'c.example', 'd.example'],
      inline: [_rule('198.51.100.0/24', kind: RuleKind.ip)],
    );
    final files = {
      for (final lists in [current, arriving])
        for (final (direction: _, :write) in lists.lists)
          write.description.digest: write.file,
    };

    final (checks: _, :change) = await reviewListUpdate(
      const [],
      (digest) async => files[digest],
      current: ruleListSetOf(current).rules,
      arriving: ruleListSetOf(arriving).rules,
    );

    expect(change, (before: 2, after: 4, added: 3, removed: 1));
  });

  test('two sets share a digest only when they are one set', () {
    final digest = ruleListSetOf(_fetched(names: ['a.example'])).digest;

    expect(ruleListSetOf(_fetched(names: ['a.example'])).digest, digest);
    expect(ruleListSetOf(_fetched(zones: ['a.example'])).digest, isNot(digest));
    expect(
      ruleListSetOf(
        _fetched(
          names: ['a.example'],
          inline: [_rule('198.51.100.0/24', kind: RuleKind.ip)],
        ),
      ).digest,
      isNot(digest),
    );
  });
}
