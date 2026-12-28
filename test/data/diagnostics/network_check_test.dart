import 'package:verqis_client/data/diagnostics/network_check.dart';
import 'package:verqis_client/data/traffic/route_explainer.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _now = DateTime.utc(2026, 9, 24, 12);

RuleListCheck _list(
  int place, {
  DateTime? updatedAt,
  RuleSourceFailure? failure,
  bool stale = false,
}) => RuleListCheck(
  place: place,
  name: 'Banks',
  source: RuleSource(
    url: 'https://lists.example/banks.txt',
    direction: RuleDirection.bypass,
    updatedAt: updatedAt,
    failure: failure,
  ),
  stale: stale,
);

NetworkCheck _check({
  List<RuleListCheck> lists = const [],
  ServerCheck? server = ServerCheck.answering,
  ExitCheck? exit = ExitCheck.throughServer,
  NamesCheck? names = NamesCheck.resolve,
  AmneziaDnsCheck? amneziaDns = AmneziaDnsCheck.notUsed,
  UdpCheck? udp = UdpCheck.notUsed,
  ProxyCheck? proxy = ProxyCheck.none,
  KillSwitchCheck? killSwitch = KillSwitchCheck.unsupported,
  RouteCheck? route = const RouteNotAsked(),
  WebRtcCheck? webRtc = WebRtcCheck.inTunnel,
}) => NetworkCheck(
  startedAt: _now,
  lists: lists,
  server: server,
  handshakeAge: const Duration(seconds: 40),
  exit: exit,
  names: names,
  amneziaDns: amneziaDns,
  udp: udp,
  proxy: proxy,
  killSwitch: killSwitch,
  route: route,
  webRtc: webRtc,
);

WebRtcCheck _webRtc(
  TrafficPolicy policy, {
  bool connected = true,
  bool proxyMode = false,
  bool? ipv6Past = false,
  bool routerKeepsStun = false,
}) => WebRtcCheck.of(
  connected: connected,
  proxyMode: proxyMode,
  policy: policy,
  ipv6Past: ipv6Past,
  routerKeepsStun: routerKeepsStun,
);

TrafficPolicy _bypassing(List<TrafficRule> rules) =>
    TrafficPolicy(rulesEnabled: true, rules: rules);

const TrafficRule _zonePast = TrafficRule(
  kind: RuleKind.zone,
  value: 'ru',
  direction: RuleDirection.bypass,
);

void main() {
  test('a list is judged by whether its rules ever arrived and how old', () {
    final never = _list(1, failure: RuleSourceFailure.unreachable);
    final failedSince = _list(
      2,
      updatedAt: _now,
      failure: RuleSourceFailure.refused,
    );
    final due = _list(3, updatedAt: _now, stale: true);
    final fresh = _list(4, updatedAt: _now);

    expect(never.verdict, CheckVerdict.failed);
    expect(failedSince.verdict, CheckVerdict.warning);
    expect(due.verdict, CheckVerdict.warning);
    expect(fresh.verdict, CheckVerdict.passed);
    expect(_check(lists: [fresh, due]).listsVerdict, CheckVerdict.warning);
    expect(_check(lists: [fresh, never]).listsVerdict, CheckVerdict.failed);
    expect(_check().listsVerdict, CheckVerdict.skipped);
  });

  test('a step still under way is written as running', () {
    final check = _check(server: null, exit: null);

    expect(check.complete, isFalse);
    expect(check.text, contains('Server          running'));
    expect(check.text, contains('Exit            running'));
    expect(check.copyWith(server: ServerCheck.silent).complete, isFalse);
    expect(
      check
          .copyWith(server: ServerCheck.silent, exit: ExitCheck.unanswered)
          .complete,
      isTrue,
    );
  });

  test('the text names lists by place and never the name or the address', () {
    final text = _check(
      lists: [
        _list(3, updatedAt: DateTime.utc(2026, 9, 20), stale: true),
        _list(5, failure: RuleSourceFailure.unreadable),
      ],
    ).text;

    expect(text, contains('Rule lists      0 of 2 fresh'));
    expect(text, contains('  #3  arrived 2026-09-20 00:00:00 UTC, due again'));
    expect(text, contains('  #5  never arrived, last fetch unreadable'));
    expect(text, isNot(contains('Banks')));
    expect(text, isNot(contains('lists.example')));
  });

  test('the route is told by direction and kind, not by what was asked', () {
    const verdict = RouteVerdict(
      address: '198.51.100.7',
      direction: RouteDirection.bypass,
      reason: RouteReason.rule,
      ruleKind: RuleKind.zone,
      ruleValue: 'bank.ru',
    );
    final text = _check(
      route: const RouteAnswered(
        RouteReport(
          target: (name: 'online.bank.ru', address: null),
          addresses: ['198.51.100.7'],
          explanation: RouteExplanation(
            engine: RouteEngine.service,
            verdicts: [verdict],
          ),
          findings: [RouteFinding(verdict)],
        ),
      ),
    ).text;

    expect(text, contains('Route           service: bypass by a zone rule'));
    expect(text, isNot(contains('bank.ru')));
    expect(text, isNot(contains('198.51.100.7')));
  });

  test('a server that stopped answering says how long ago it last did', () {
    final text = _check(server: ServerCheck.stale).text;

    expect(text, contains('stopped answering, handshake 00:00:40 ago'));
  });

  group('where WebRTC leaves from', () {
    test('nothing routed past keeps it inside', () {
      expect(_webRtc(TrafficPolicy.empty), WebRtcCheck.inTunnel);
      expect(
        _webRtc(TrafficPolicy(rules: const [_zonePast])),
        WebRtcCheck.inTunnel,
        reason: 'the rules are switched off',
      );
    });

    test('a bypass rule shows the real address unless the router keeps it', () {
      final policy = _bypassing(const [_zonePast]);

      expect(_webRtc(policy), WebRtcCheck.pastByRules);
      expect(_webRtc(policy, routerKeepsStun: true), WebRtcCheck.kept);
      expect(
        _webRtc(policy.copyWith(stunInTunnel: false), routerKeepsStun: true),
        WebRtcCheck.pastByRules,
      );
    });

    test('an address rule is a route the router never reads', () {
      final policy = _bypassing(const [
        _zonePast,
        TrafficRule(
          kind: RuleKind.ip,
          value: '198.51.100.0/24',
          direction: RuleDirection.bypass,
        ),
      ]);

      expect(_webRtc(policy, routerKeepsStun: true), WebRtcCheck.pastByRules);
    });

    test('the proxy, the bypass default and IPv6 are told apart', () {
      final policy = _bypassing(const [_zonePast]);

      expect(_webRtc(policy, connected: false), WebRtcCheck.noSession);
      expect(_webRtc(policy, proxyMode: true), WebRtcCheck.proxyMode);
      expect(
        _webRtc(policy.copyWith(defaultDirection: RuleDirection.bypass)),
        WebRtcCheck.defaultPast,
      );
      expect(
        _webRtc(TrafficPolicy.empty, ipv6Past: true),
        WebRtcCheck.ipv6Past,
      );
      expect(WebRtcCheck.defaultPast.verdict, CheckVerdict.skipped);
      expect(WebRtcCheck.ipv6Past.verdict, CheckVerdict.warning);
    });

    test('a session whose IPv6 is not read is not called inside', () {
      expect(
        _webRtc(TrafficPolicy.empty, ipv6Past: null),
        WebRtcCheck.ipv6Unknown,
      );
      expect(
        _webRtc(_bypassing(const [_zonePast]), ipv6Past: null),
        WebRtcCheck.pastByRules,
        reason: 'the rules send it past whatever IPv6 does',
      );
      expect(WebRtcCheck.ipv6Unknown.verdict, CheckVerdict.skipped);
      expect(
        _check(webRtc: WebRtcCheck.ipv6Unknown).text,
        contains('WebRTC          not told: the running session was not read'),
      );
    });

    test('the step is part of a complete check and of its text', () {
      expect(_check(webRtc: null).complete, isFalse);
      expect(
        _check(webRtc: WebRtcCheck.pastByRules).text,
        contains('WebRTC          rules send addresses past the tunnel'),
      );
    });
  });

  group('AmneziaDNS', () {
    test('is written only for a session that asks it', () {
      expect(_check().text, isNot(contains('AmneziaDNS')));
      expect(_check(amneziaDns: null).complete, isFalse);
      expect(
        _check(
          amneziaDns: const AmneziaDnsCheck(
            AmneziaDnsOutcome.resolves,
            elapsed: Duration(milliseconds: 34),
          ),
        ).text,
        contains('AmneziaDNS      resolves, 34 ms'),
      );
    });

    test('failing is softened only where the system resolver answered', () {
      const silent = AmneziaDnsCheck(AmneziaDnsOutcome.silent);

      final rescued = _check(amneziaDns: silent);
      expect(rescued.systemResolves, isTrue);
      expect(rescued.amneziaDnsVerdict, CheckVerdict.warning);
      expect(
        rescued.text,
        allOf(
          contains(
            'does not answer, names still resolve through the system resolver',
          ),
          isNot(contains('second resolver')),
        ),
      );

      final stranded = _check(amneziaDns: silent, names: NamesCheck.fail);
      expect(stranded.systemResolves, isFalse);
      expect(stranded.amneziaDnsVerdict, CheckVerdict.failed);
    });

    test('names resolving beside a working AmneziaDNS are not remarked', () {
      final check = _check(
        amneziaDns: const AmneziaDnsCheck(AmneziaDnsOutcome.resolves),
      );

      expect(check.systemResolves, isFalse);
      expect(check.amneziaDnsVerdict, CheckVerdict.passed);
    });
  });

  test('UDP is written only for an XRay session', () {
    expect(_check().text, isNot(contains('UDP')));
    expect(_check(udp: null).complete, isFalse);
    final dropped = _check(udp: UdpCheck.dropped);
    expect(
      dropped.text,
      contains('UDP             not carried: only TCP answered'),
    );
    expect(dropped.udp?.verdict, CheckVerdict.failed);
    expect(UdpCheck.unanswered.verdict, CheckVerdict.skipped);
  });

  test('the system proxy is written only where there is one to read', () {
    expect(
      _check(proxy: ProxyCheck.dead).text,
      contains('System proxy    nothing listens on its port'),
    );
    expect(_check(proxy: ProxyCheck.dead).complete, isTrue);
    expect(_check(proxy: null).complete, isFalse);
    expect(
      _check(proxy: ProxyCheck.unsupported).text,
      isNot(contains('System proxy')),
    );
  });

  test('the kill switch is written only where this app keeps it', () {
    final leaking = _check(killSwitch: KillSwitchCheck.leaks);
    expect(
      leaking.text,
      contains('Kill switch     leaks: a request past the tunnel was answered'),
    );
    expect(leaking.killSwitch?.verdict, CheckVerdict.failed);
    expect(KillSwitchCheck.holds.verdict, CheckVerdict.passed);
    expect(KillSwitchCheck.unanswered.verdict, CheckVerdict.skipped);
    expect(_check(killSwitch: null).complete, isFalse);
    expect(_check().text, isNot(contains('Kill switch')));
  });
}
