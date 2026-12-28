import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/traffic/sites_providers.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficRule _rule(
  RuleKind kind,
  String value, {
  RuleDirection direction = RuleDirection.tunnel,
}) => TrafficRule(kind: kind, value: value, direction: direction);

/// The desktop service, which turns names into routes.
RuleCircumstances _session(VpnProtocol protocol) => (
  protocol: protocol,
  onDesktop: true,
  routesNames: true,
  flowConditions: true,
  systemDns: false,
  keepsRuleLists: true,
  matchesCategories: true,
  tablesMissing: false,
  sets: null,
);

final List<TrafficRule> _rules = [
  _rule(RuleKind.domain, 'zeta.example'),
  _rule(RuleKind.ip, '11.231.193.22/32', direction: RuleDirection.bypass),
  _rule(RuleKind.zone, 'xn--p1ai'),
  _rule(RuleKind.ip, '1.1.1.1/32', direction: RuleDirection.block),
  _rule(RuleKind.geoip, 'ru', direction: RuleDirection.bypass),
];

List<String> _values(List<TrafficRule> rules) => [
  for (final rule in rules) rule.value,
];

void main() {
  group('what the list of rules shows', () {
    test('the stored order is the one nobody asked to change', () {
      expect(_values(viewRules(_rules, query: '')), _values(_rules));
    });

    test('the search matches both forms of a name', () {
      expect(_values(viewRules(_rules, query: 'рф')), ['xn--p1ai']);
      expect(_values(viewRules(_rules, query: 'XN--P1')), ['xn--p1ai']);
      expect(_values(viewRules(_rules, query: 'zeta')), ['zeta.example']);
    });

    test('a category whose own name matches keeps everything in it', () {
      expect(viewRules(_rules, query: 'work', groupName: 'Work'), hasLength(5));
      expect(viewRules(_rules, query: 'work', groupName: 'Home'), isEmpty);
    });

    test('an empty set of filters means every one of them', () {
      expect(viewRules(_rules, query: ''), hasLength(5));
      expect(
        _values(
          viewRules(_rules, query: '', directions: {RuleDirection.block}),
        ),
        ['1.1.1.1/32'],
      );
      expect(
        viewRules(_rules, query: '', kinds: {RuleKind.ip, RuleKind.zone}),
        hasLength(3),
      );
    });

    test('the two filters narrow together', () {
      expect(
        _values(
          viewRules(
            _rules,
            query: '',
            directions: {RuleDirection.bypass},
            kinds: {RuleKind.ip},
          ),
        ),
        ['11.231.193.22/32'],
      );
    });

    test('by value the addresses go by their numbers', () {
      expect(
        _values(
          viewRules(
            _rules,
            query: '',
            kinds: {RuleKind.ip},
            order: RulesOrder.value,
          ),
        ),
        ['1.1.1.1/32', '11.231.193.22/32'],
      );
    });

    test('by value the names go by the letters they are shown with', () {
      expect(
        _values(
          viewRules(
            _rules,
            query: '',
            kinds: {RuleKind.domain, RuleKind.zone},
            order: RulesOrder.value,
          ),
        ),
        ['zeta.example', 'xn--p1ai'],
      );
    });

    test('by kind the list falls into blocks', () {
      expect(
        viewRules(
          _rules,
          query: '',
          order: RulesOrder.kind,
        ).map((rule) => rule.kind).toList(),
        [
          RuleKind.ip,
          RuleKind.ip,
          RuleKind.domain,
          RuleKind.zone,
          RuleKind.geoip,
        ],
      );
    });

    test('the filters run before the order, not after it', () {
      expect(
        _values(viewRules(_rules, query: '1.1.1.1', order: RulesOrder.value)),
        ['1.1.1.1/32'],
      );
    });
  });

  group('the lists of the rules screen', () {
    const work = RuleGroup(id: 'g1', name: 'Work');
    final policy = TrafficPolicy(
      groups: const [work],
      rules: [
        ..._rules,
        for (final value in ['b.example', 'a.example'])
          TrafficRule(
            kind: RuleKind.domain,
            value: value,
            direction: RuleDirection.tunnel,
            groupId: work.id,
          ),
      ],
    );
    final keyRules = [
      _rule(RuleKind.zone, 'office.example'),
      _rule(RuleKind.ip, '10.0.0.0/8'),
    ];

    ArrangedRules arrange(
      RulesArranger arranger, {
      TrafficPolicy? of,
      String query = '',
      Set<RuleDirection> directions = const {},
      Set<RuleKind> kinds = const {},
      Set<RuleIdle> idle = const {},
      RuleCircumstances? under,
      RulesOrder order = RulesOrder.kind,
      bool bypass = true,
    }) => arranger.arrange(
      of ?? policy,
      keyRules: keyRules,
      query: query,
      directions: directions,
      kinds: kinds,
      idle: idle,
      circumstances: under ?? _session(VpnProtocol.xray),
      order: order,
      bypass: bypass,
    );

    test('only the rules outside the categories are sorted', () {
      final arranged = arrange(RulesArranger());

      expect(_values(arranged.ungrouped), [
        '1.1.1.1/32',
        '11.231.193.22/32',
        'zeta.example',
        'xn--p1ai',
        'ru',
      ]);
      expect(arranged.groups.single.group, work);
      expect(_values(arranged.groups.single.rules), ['b.example', 'a.example']);
      expect(_values(arranged.fromKey), ['office.example', '10.0.0.0/8']);
    });

    test('are kept until one of the things they come from changes', () {
      final arranger = RulesArranger();
      final first = arrange(arranger);

      expect(arrange(arranger), same(first));
      for (final (changed, again) in [
        ('the query', () => arrange(arranger, query: 'example')),
        (
          'a direction',
          () => arrange(arranger, directions: {RuleDirection.block}),
        ),
        ('a kind', () => arrange(arranger, kinds: {RuleKind.ip})),
        ('the order', () => arrange(arranger, order: RulesOrder.added)),
        ('the bypass', () => arrange(arranger, bypass: false)),
        (
          'a reason not to act',
          () => arrange(arranger, idle: {RuleIdle.switchedOff}),
        ),
        (
          'the session',
          () => arrange(arranger, under: _session(VpnProtocol.awg)),
        ),
        ('the policy', () => arrange(arranger, of: policy.copyWith())),
      ]) {
        final kept = arrange(arranger);
        expect(again(), isNot(same(kept)), reason: changed);
      }
      expect(_values(arrange(arranger, kinds: {RuleKind.ip}).ungrouped), [
        '1.1.1.1/32',
        '11.231.193.22/32',
      ]);
    });

    test('are filtered by why a rule does not act under the session', () {
      final quic = FlowCondition.of(network: RuleNetwork.udp);
      final flows = TrafficPolicy(
        groups: const [RuleGroup(id: 'off', name: 'Off', enabled: false)],
        rules: [
          for (final direction in [RuleDirection.bypass, RuleDirection.block])
            TrafficRule(
              kind: RuleKind.ip,
              value: '${direction.index}.0.0.0/8',
              direction: direction,
              flow: quic,
            ),
          const TrafficRule(
            kind: RuleKind.ip,
            value: '7.0.0.0/8',
            direction: RuleDirection.bypass,
            groupId: 'off',
          ),
          const TrafficRule(
            kind: RuleKind.zone,
            value: 'office.example',
            direction: RuleDirection.bypass,
          ),
        ],
      );
      final arranger = RulesArranger();
      ArrangedRules idle(VpnProtocol protocol) => arrange(
        arranger,
        of: flows,
        idle: {RuleIdle.flowNotRoutable},
        under: _session(protocol),
      );

      final routed = idle(VpnProtocol.awg);
      expect(_values(routed.ungrouped), ['1.0.0.0/8']);
      expect(routed.fromKey, isEmpty);
      expect(routed.idle, {
        RuleIdle.flowNotRoutable: 1,
        RuleIdle.switchedOff: 1,
        RuleIdle.overridden: 1,
      });

      final classified = idle(VpnProtocol.xray);
      expect(classified.ungrouped, isEmpty);
      expect(classified.idle, {
        RuleIdle.switchedOff: 1,
        RuleIdle.overridden: 1,
      });
    });
  });
}
