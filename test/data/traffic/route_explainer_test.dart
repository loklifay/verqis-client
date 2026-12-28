import 'package:verqis_client/data/traffic/route_explainer.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tunnel/fake_tunnel_channel.dart';

const RuleGroup _banks = RuleGroup(id: 'banks', name: 'Банки');

TrafficPolicy _policy(List<TrafficRule> rules) =>
    TrafficPolicy(rulesEnabled: true, rules: rules, groups: const [_banks]);

TrafficRule _rule(
  RuleKind kind,
  String value,
  RuleDirection direction, {
  String? groupId,
}) => TrafficRule(
  kind: kind,
  value: value,
  direction: direction,
  groupId: groupId,
);

RouteExplanation _answer(RouteEngine engine, List<RouteVerdict> verdicts) =>
    RouteExplanation(engine: engine, verdicts: verdicts);

void main() {
  group('what the field is read as', () {
    test('an address stands as it is typed', () {
      expect(routeTargetOf(' 198.51.100.7 '), (
        name: '',
        address: '198.51.100.7',
      ));
    });

    test('a link is its host, in the form the rules are stored in', () {
      expect(routeTargetOf('https://Пример.рф/path?x=1'), (
        name: 'xn--e1afmkfd.xn--p1ai',
        address: null,
      ));
    });

    test('neither is nothing to ask about', () {
      expect(routeTargetOf('   '), isNull);
      expect(routeTargetOf('not a name'), isNull);
    });
  });

  group('asking the engine', () {
    test('a name is asked about with what it resolved to', () async {
      final channel = FakeTunnelChannel()
        ..routeAnswer = _answer(RouteEngine.classifier, const [
          RouteVerdict(
            address: '198.51.100.7',
            direction: RouteDirection.tunnel,
            reason: RouteReason.byDefault,
          ),
        ]);
      final explainer = RouteExplainer(
        channel,
        lookup: (_) async => ['198.51.100.7', '198.51.100.7', '2001:db8::7'],
      );

      final report = await explainer.explain((
        name: 'example.com',
        address: null,
      ), TrafficPolicy.empty);

      expect(channel.routeQuestions.single.name, 'example.com');
      expect(channel.routeQuestions.single.addresses, [
        '198.51.100.7',
        '2001:db8::7',
      ]);
      expect(report.findings.single.verdict.direction, RouteDirection.tunnel);
      expect(report.unresolved, isFalse);
    });

    test('an app is asked about with the address, and an answer without it '
        'is told apart', () async {
      final channel = FakeTunnelChannel()
        ..routeAnswer = _answer(RouteEngine.service, const [
          RouteVerdict(
            address: '198.51.100.7',
            direction: RouteDirection.tunnel,
            reason: RouteReason.byDefault,
          ),
        ]);
      final explainer = RouteExplainer(channel);
      const target = (name: '', address: '198.51.100.7');

      final named = await explainer.explain(
        target,
        TrafficPolicy.empty,
        app: 'com.example.game',
      );
      final unnamed = await explainer.explain(target, TrafficPolicy.empty);

      expect(channel.routeQuestions.first.app, 'com.example.game');
      expect(named.appUnanswered, isTrue);
      expect(unnamed.appUnanswered, isFalse);
    });

    test('a name that resolved to nothing is still asked about', () async {
      final channel = FakeTunnelChannel();
      final explainer = RouteExplainer(channel, lookup: (_) async => []);

      final report = await explainer.explain((
        name: 'example.com',
        address: null,
      ), TrafficPolicy.empty);

      expect(channel.routeQuestions.single.addresses, isEmpty);
      expect(report.unresolved, isTrue);
      expect(report.explanation, isNull);
    });

    test('rules for some flows alone are named where the engine left them '
        'out', () async {
      TrafficRule rule(String value, {RuleNetwork? network, int? port}) =>
          TrafficRule(
            kind: value.contains('/') ? RuleKind.ip : RuleKind.zone,
            value: value,
            direction: RuleDirection.block,
            flow: FlowCondition.of(
              network: network,
              ports: [if (port != null) PortRange.single(port)],
            ),
          );
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          rule('example.com', network: RuleNetwork.udp, port: 443),
          rule('www.example.com', network: RuleNetwork.tcp, port: 443),
          rule('198.51.100.0/24', port: 8443),
          rule('com'),
          rule('example.org', network: RuleNetwork.udp),
        ],
      );
      Future<List<String>> uncounted(RouteEngine engine) async {
        final channel = FakeTunnelChannel()
          ..routeAnswer = _answer(engine, const [
            RouteVerdict(
              address: '198.51.100.7',
              direction: RouteDirection.tunnel,
              reason: RouteReason.byDefault,
            ),
          ]);
        final report = await RouteExplainer(
          channel,
          lookup: (_) async => ['198.51.100.7'],
        ).explain((name: 'www.example.com', address: null), policy);
        return [for (final rule in report.uncounted) rule.value];
      }

      expect(await uncounted(RouteEngine.classifier), [
        'example.com',
        'www.example.com',
        '198.51.100.0/24',
      ]);
      expect(await uncounted(RouteEngine.xray), [
        'example.com',
        '198.51.100.0/24',
      ]);
    });

    test('a stand-in out of the pool is told from a real address', () async {
      Future<RouteReport> resolvingTo(String address) => RouteExplainer(
        FakeTunnelChannel(),
        lookup: (_) async => [address],
      ).explain((name: 'example.com', address: null), TrafficPolicy.empty);

      expect((await resolvingTo('198.19.4.2')).pooled, isTrue);
      expect((await resolvingTo('198.51.100.7')).pooled, isFalse);
    });
  });

  group('the answer read back as the rules on the screen', () {
    test('a rule the engine named is found with its category', () {
      final findings = attributeRoute(
        _answer(RouteEngine.classifier, const [
          RouteVerdict(
            direction: RouteDirection.bypass,
            reason: RouteReason.rule,
            ruleKind: RuleKind.zone,
            ruleValue: 'bank.ru',
          ),
        ]),
        _policy([
          _rule(
            RuleKind.zone,
            'bank.ru',
            RuleDirection.bypass,
            groupId: _banks.id,
          ),
        ]),
        name: 'online.bank.ru',
      );

      expect(findings.single.rule?.value, 'bank.ru');
      expect(findings.single.groupName, 'Банки');
    });

    // The core names the routing rule, which holds every zone of one direction.
    test('a zone the core matched is the one the name sits under', () {
      final findings = attributeRoute(
        _answer(RouteEngine.xray, const [
          RouteVerdict(
            direction: RouteDirection.bypass,
            reason: RouteReason.rule,
            ruleKind: RuleKind.zone,
          ),
        ]),
        _policy([
          _rule(RuleKind.zone, 'ru', RuleDirection.tunnel),
          _rule(RuleKind.zone, 'other.ru', RuleDirection.bypass),
          _rule(RuleKind.zone, 'bank.ru', RuleDirection.bypass),
        ]),
        name: 'online.bank.ru',
      );

      expect(findings.single.rule?.value, 'bank.ru');
      expect(findings.single.verdict.ruleValue, 'bank.ru');
    });

    test('an address rule the core matched is the narrowest one', () {
      final findings = attributeRoute(
        _answer(RouteEngine.xray, const [
          RouteVerdict(
            address: '198.51.100.7',
            direction: RouteDirection.block,
            reason: RouteReason.rule,
            ruleKind: RuleKind.ip,
          ),
        ]),
        _policy([
          _rule(RuleKind.ip, '198.51.0.0/16', RuleDirection.block),
          _rule(RuleKind.ip, '198.51.100.0/24', RuleDirection.block),
        ]),
        name: '',
      );

      expect(findings.single.rule?.value, '198.51.100.0/24');
    });

    test('a route of the service is the rule it was laid for', () {
      final policy = _policy([
        _rule(RuleKind.ip, '203.0.113.0/24', RuleDirection.bypass),
        _rule(RuleKind.domain, 'bank.ru', RuleDirection.bypass),
      ]);

      final findings = attributeRoute(
        _answer(RouteEngine.service, const [
          RouteVerdict(
            direction: RouteDirection.bypass,
            reason: RouteReason.route,
            prefix: '203.0.113.0/24',
          ),
          RouteVerdict(
            direction: RouteDirection.bypass,
            reason: RouteReason.route,
            prefix: '198.51.100.7/32',
          ),
          RouteVerdict(
            direction: RouteDirection.bypass,
            reason: RouteReason.route,
            prefix: '192.168.0.0/16',
          ),
        ]),
        policy,
        name: '',
      );

      expect(findings[0].rule?.kind, RuleKind.ip);
      expect(
        findings[1].rule,
        isNull,
        reason: 'a name is matched as a name and lays no route of its own',
      );
      expect(findings[2].rule, isNull);
      expect(findings[2].localNetwork, isTrue);
    });

    test(
      'the rule the classifier lays for a named local network is the bypass',
      () {
        final findings = attributeRoute(
          _answer(RouteEngine.classifier, const [
            RouteVerdict(
              direction: RouteDirection.bypass,
              reason: RouteReason.rule,
              ruleKind: RuleKind.ip,
              ruleValue: '100.64.5.0/24',
            ),
          ]),
          TrafficPolicy(extraLocalNetworks: ['100.64.5.0/24']),
          name: '',
        );

        expect(findings.single.rule, isNull);
        expect(findings.single.localNetwork, isTrue);
      },
    );

    test('a rule the policy no longer holds is not guessed at', () {
      final findings = attributeRoute(
        _answer(RouteEngine.classifier, const [
          RouteVerdict(
            direction: RouteDirection.tunnel,
            reason: RouteReason.rule,
            ruleKind: RuleKind.domain,
            ruleValue: 'gone.example',
          ),
        ]),
        _policy(const []),
        name: 'gone.example',
      );

      expect(findings.single.rule, isNull);
      expect(findings.single.verdict.ruleValue, 'gone.example');
    });
  });
}
