import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/rule_list.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficRule? _rule(RuleKind kind, String value) =>
    parseRule(kind: kind, value: value, direction: RuleDirection.tunnel);

void main() {
  group('addresses', () {
    test('a bare address gets the prefix that says «this one»', () {
      expect(_rule(RuleKind.ip, '203.0.113.7')?.value, '203.0.113.7/32');
      expect(_rule(RuleKind.ip, '2001:db8::1')?.value, '2001:db8::1/128');
    });

    test('a subnet keeps its prefix', () {
      expect(_rule(RuleKind.ip, '203.0.113.0/24')?.value, '203.0.113.0/24');
      expect(_rule(RuleKind.ip, '2001:db8::/32')?.value, '2001:db8::/32');
    });

    test('a prefix with host bits in it is the network it names', () {
      expect(_rule(RuleKind.ip, '192.168.1.5/16')?.value, '192.168.0.0/16');
      expect(_rule(RuleKind.ip, '2001:db8::1/32')?.value, '2001:db8::/32');
    });

    test('an impossible prefix is not an address', () {
      expect(_rule(RuleKind.ip, '203.0.113.0/33'), isNull);
      expect(_rule(RuleKind.ip, '203.0.113.256'), isNull);
      expect(_rule(RuleKind.ip, '203.0.113.0/24/8'), isNull);
      expect(_rule(RuleKind.ip, 'example.ru'), isNull);
    });
  });

  group('patterns', () {
    test('a pattern is stored exactly as it was typed', () {
      expect(
        _rule(RuleKind.regex, r'  ^.+\.googlevideo\.com$  ')?.value,
        r'^.+\.googlevideo\.com$',
      );
    });

    test('what the two engines share is accepted', () {
      for (final pattern in [
        r'^.+\.googlevideo\.com$',
        r'.*\.(cdn|static)\.example\.(com|net)$',
        r'^ads?[0-9]{1,3}\.',
        r'(?:www\.)?example\.com',
        r'[a-z0-9-]+\.example\.(?:co\.uk|com)',
        r'\bexample\b',
        r'^[^.]+\.example\.com$',
      ]) {
        expect(regexProblem(pattern), isNull, reason: pattern);
      }
    });

    /// `\A` and `[[:alpha:]]` mean one thing to RE2 and another to Dart.
    test('what the two engines read differently is refused', () {
      for (final pattern in [
        r'\Aexample\.com\z',
        r'[[:alpha:]]+\.example\.com',
        r'(?i)example\.com',
        r'example(?=\.com)',
        r'(?<!ads\.)example\.com',
        r'(a)\1',
        r'\pL+\.example',
      ]) {
        expect(
          regexProblem(pattern),
          RegexProblem.unsupported,
          reason: pattern,
        );
      }
    });

    test('a pattern that is not one at all is a syntax problem', () {
      expect(regexProblem('('), RegexProblem.syntax);
      expect(regexProblem('a{2,1}'), RegexProblem.syntax);
      expect(regexProblem('   '), RegexProblem.syntax);
    });

    test('a pattern longer than the limit is refused', () {
      expect(regexProblem('a' * regexRuleMaxLength), isNull);
      expect(
        regexProblem('a' * (regexRuleMaxLength + 1)),
        RegexProblem.tooLong,
      );
    });

    test('a refused pattern is not a rule', () {
      expect(_rule(RuleKind.regex, r'example(?=\.com)'), isNull);
      expect(_rule(RuleKind.regex, '('), isNull);
    });

    test('a pattern on its way to being written says nothing', () {
      for (final pattern in [
        '',
        '   ',
        '^',
        '^(',
        '^(?',
        '(?:www',
        r'[a-z',
        r'[a-z0-9-',
        r'^[^.',
        r'example\',
        r'^.+\.googlevideo\.com$',
      ]) {
        expect(regexProblemWhileTyping(pattern), isNull, reason: pattern);
      }
    });

    test('what more typing cannot take back is said at once', () {
      for (final pattern in [
        r'^(?!',
        r'example(?=',
        r'[[:alpha:]',
        r'\A',
        r'\pL',
        r'(a)\1',
      ]) {
        expect(
          regexProblemWhileTyping(pattern),
          RegexProblem.unsupported,
          reason: pattern,
        );
      }
      expect(
        regexProblemWhileTyping('a' * (regexRuleMaxLength + 1)),
        RegexProblem.tooLong,
      );
    });

    test('a name is claimed whatever case it arrives in', () {
      final rule = _rule(RuleKind.regex, r'^.+\.googlevideo\.com$')!;

      expect(ruleMatchesName(rule, 'r5---sn.googlevideo.com'), isTrue);
      expect(ruleMatchesName(rule, 'RR2.GoogleVideo.Com'), isTrue);
      expect(ruleMatchesName(rule, 'googlevideo.com'), isFalse);
    });

    test('a pattern needs something that routes names', () {
      final rule = _rule(RuleKind.regex, r'\.example\.com$')!;

      expect(
        kindUnsupportedReason(
          rule,
          protocol: VpnProtocol.awg,
          routesNames: false,
        ),
        RuleUnsupportedReason.namesNotRoutable,
      );
      expect(
        kindUnsupportedReason(
          rule,
          protocol: VpnProtocol.awg,
          routesNames: true,
        ),
        isNull,
      );
      expect(
        kindUnsupportedReason(
          rule,
          protocol: VpnProtocol.xray,
          routesNames: false,
        ),
        isNull,
      );
    });
  });

  group('under the network\'s DNS', () {
    test('a name does not act, as nothing watches the answers', () {
      final rule = _rule(RuleKind.zone, 'ru')!;

      expect(
        kindUnsupportedReason(
          rule,
          protocol: VpnProtocol.awg,
          routesNames: true,
          systemDns: true,
        ),
        RuleUnsupportedReason.namesOnSystemDns,
      );
    });

    test('an address and a country still act', () {
      for (final rule in [
        _rule(RuleKind.ip, '203.0.113.0/24')!,
        _rule(RuleKind.geoip, 'ru')!,
      ]) {
        expect(
          kindUnsupportedReason(
            rule,
            protocol: VpnProtocol.awg,
            routesNames: true,
            systemDns: true,
          ),
          isNull,
          reason: rule.kind.name,
        );
      }
    });

    test('acts only on the desktop and only for the WireGuard family', () {
      expect(
        systemDnsActs(true, onDesktop: true, protocol: VpnProtocol.awg),
        isTrue,
      );
      expect(
        systemDnsActs(true, onDesktop: false, protocol: VpnProtocol.awg),
        isFalse,
      );
      expect(
        systemDnsActs(true, onDesktop: true, protocol: VpnProtocol.xray),
        isFalse,
      );
    });
  });

  group('names', () {
    test('what people paste becomes a name', () {
      expect(
        _rule(RuleKind.domain, 'https://example.ru/path')?.value,
        'example.ru',
      );
      expect(_rule(RuleKind.zone, '*.example.ru')?.value, 'example.ru');
      expect(_rule(RuleKind.zone, '.ru')?.value, 'ru');
      expect(_rule(RuleKind.domain, 'Example.RU.')?.value, 'example.ru');
    });

    test('an international name is stored in punycode and shown as typed', () {
      final rule = _rule(RuleKind.zone, 'рф');

      expect(rule?.value, 'xn--p1ai');
      expect(rule?.displayValue, 'рф');
    });

    test('both forms of the same name are the same rule', () {
      expect(_rule(RuleKind.zone, 'рф'), _rule(RuleKind.zone, 'xn--p1ai'));
    });

    test('what is not a name is refused', () {
      expect(_rule(RuleKind.domain, ''), isNull);
      expect(_rule(RuleKind.domain, 'example..ru'), isNull);
      expect(_rule(RuleKind.domain, 'https://'), isNull);
    });

    test('a broken address is not taken for a name', () {
      expect(_rule(RuleKind.domain, '203.0.113.0/33'), isNull);
      expect(_rule(RuleKind.domain, '300.1.1.1'), isNull);
      expect(_rule(RuleKind.zone, '*.10.0.0'), isNull);
      expect(_rule(RuleKind.domain, '1.example.ru')?.value, '1.example.ru');
    });
  });

  group('sets', () {
    test('a code is lowercased', () {
      expect(_rule(RuleKind.geoip, 'RU')?.value, 'ru');
      expect(
        _rule(RuleKind.geosite, 'category-ads-all')?.value,
        'category-ads-all',
      );
      expect(_rule(RuleKind.geosite, 'google@ads')?.value, 'google@ads');
    });

    test('a code with spaces or slashes is not one', () {
      expect(_rule(RuleKind.geoip, 'ru ru'), isNull);
      expect(_rule(RuleKind.geoip, 'ru/24'), isNull);
    });
  });

  group('lists', () {
    test('no text is read as a list, only a digest is its value', () {
      expect(_rule(RuleKind.list, 'a' * 64), isNull);
      expect(normalizeRuleValue(RuleKind.list, 'a' * 64), 'a' * 64);
      expect(normalizeRuleValue(RuleKind.list, 'A' * 64), isNull);
      expect(normalizeRuleValue(RuleKind.list, 'a' * 63), isNull);
    });

    test('a name falls under a list only through what the list holds', () {
      final list = TrafficRule(
        kind: RuleKind.list,
        value: 'a' * 64,
        direction: RuleDirection.bypass,
      );
      const index = RuleListIndex(
        names: {'ads.example.net'},
        zones: {'example.com'},
      );
      RuleListIndex? lists(String digest) => digest == 'a' * 64 ? index : null;

      expect(ruleMatchesName(list, 'cdn.example.com', lists: lists), isTrue);
      expect(ruleMatchesName(list, 'ads.example.net', lists: lists), isTrue);
      expect(ruleMatchesName(list, 'x.ads.example.net', lists: lists), isFalse);
      expect(ruleMatchesName(list, 'cdn.example.com'), isFalse);
      expect(
        index.specificityOf('cdn.example.com'),
        nameSpecificityOf('example.com', exact: false),
      );
    });

    test('a name is held by itself before its deepest zone', () {
      const index = RuleListIndex(
        names: {'cdn.example.com'},
        zones: {'example.com', 'cdn.example.com'},
      );

      expect(index.entryOf('cdn.example.com'), (
        value: 'cdn.example.com',
        zone: false,
      ));
      expect(index.entryOf('a.cdn.example.com'), (
        value: 'cdn.example.com',
        zone: true,
      ));
      expect(index.entryOf('example.net'), isNull);
    });
  });

  group('what a protocol can express', () {
    TrafficRule ruleOf(RuleKind kind, RuleDirection direction) =>
        TrafficRule(kind: kind, value: 'ru', direction: direction);

    test('XRay expresses everything', () {
      for (final kind in RuleKind.values) {
        for (final direction in RuleDirection.values) {
          expect(
            kindUnsupportedReason(
              ruleOf(kind, direction),
              protocol: VpnProtocol.xray,
              routesNames: false,
            ),
            isNull,
          );
        }
      }
    });

    test(
      'a zone on the WireGuard family needs something that routes names',
      () {
        expect(
          kindUnsupportedReason(
            ruleOf(RuleKind.zone, RuleDirection.tunnel),
            protocol: VpnProtocol.awg,
            routesNames: false,
          ),
          RuleUnsupportedReason.namesNotRoutable,
        );
        expect(
          kindUnsupportedReason(
            ruleOf(RuleKind.zone, RuleDirection.tunnel),
            protocol: VpnProtocol.awg,
            routesNames: true,
          ),
          isNull,
        );
      },
    );

    test('a rule about one name needs names routed, as a zone does', () {
      expect(
        kindUnsupportedReason(
          ruleOf(RuleKind.domain, RuleDirection.tunnel),
          protocol: VpnProtocol.awg,
          routesNames: true,
        ),
        isNull,
      );
      expect(
        kindUnsupportedReason(
          ruleOf(RuleKind.domain, RuleDirection.tunnel),
          protocol: VpnProtocol.awg,
          routesNames: false,
        ),
        RuleUnsupportedReason.namesNotRoutable,
      );
    });

    test('a country acts where something routes names, and not otherwise', () {
      expect(
        kindUnsupportedReason(
          ruleOf(RuleKind.geoip, RuleDirection.tunnel),
          protocol: VpnProtocol.wireGuard,
          routesNames: true,
        ),
        isNull,
      );
      expect(
        kindUnsupportedReason(
          ruleOf(RuleKind.geoip, RuleDirection.tunnel),
          protocol: VpnProtocol.wireGuard,
          routesNames: false,
        ),
        RuleUnsupportedReason.namesNotRoutable,
      );
    });

    test('a category of names needs a service that matches them', () {
      RuleUnsupportedReason? reasonFor(
        VpnProtocol protocol, {
        bool systemDns = false,
      }) => kindUnsupportedReason(
        ruleOf(RuleKind.geosite, RuleDirection.tunnel),
        protocol: protocol,
        routesNames: true,
        systemDns: systemDns,
        matchesCategories: systemDns,
      );

      expect(reasonFor(VpnProtocol.awg), RuleUnsupportedReason.setsNotMatched);
      expect(
        reasonFor(VpnProtocol.awg, systemDns: true),
        RuleUnsupportedReason.namesOnSystemDns,
      );
      expect(reasonFor(VpnProtocol.xray), isNull);
    });

    test('the matrix of kind, protocol and capability', () {
      const wireGuardFamily = [VpnProtocol.awg, VpnProtocol.wireGuard];
      const xrayFamily = [VpnProtocol.xray, VpnProtocol.ssXray];

      for (final protocol in xrayFamily) {
        for (final kind in RuleKind.values) {
          for (final routesNames in [false, true]) {
            expect(
              kindUnsupportedReason(
                ruleOf(kind, RuleDirection.tunnel),
                protocol: protocol,
                routesNames: routesNames,
              ),
              isNull,
              reason: '$kind on $protocol',
            );
          }
        }
      }

      for (final protocol in wireGuardFamily) {
        expect(
          <RuleKind, RuleUnsupportedReason?>{
            for (final kind in RuleKind.values)
              kind: kindUnsupportedReason(
                ruleOf(kind, RuleDirection.tunnel),
                protocol: protocol,
                routesNames: true,
              ),
          },
          {
            RuleKind.ip: null,
            RuleKind.domain: null,
            RuleKind.zone: null,
            RuleKind.regex: null,
            RuleKind.geoip: null,
            RuleKind.geosite: null,
            RuleKind.list: null,
          },
          reason: '$protocol where names are routed',
        );
        for (final kind in [
          RuleKind.zone,
          RuleKind.regex,
          RuleKind.geoip,
          RuleKind.list,
        ]) {
          expect(
            kindUnsupportedReason(
              ruleOf(kind, RuleDirection.tunnel),
              protocol: protocol,
              routesNames: false,
            ),
            RuleUnsupportedReason.namesNotRoutable,
            reason: '$kind on $protocol where names are not routed',
          );
        }
      }

      expect(
        kindUnsupportedReason(
          ruleOf(RuleKind.zone, RuleDirection.block),
          protocol: null,
          routesNames: true,
        ),
        isNull,
      );
    });

    test('a list acts where names do, unless the service keeps no lists', () {
      final list = TrafficRule(
        kind: RuleKind.list,
        value: 'a' * 64,
        direction: RuleDirection.bypass,
      );

      expect(
        kindUnsupportedReason(
          list,
          protocol: VpnProtocol.awg,
          routesNames: true,
          keepsRuleLists: false,
        ),
        RuleUnsupportedReason.listsNotKept,
      );
      expect(
        kindUnsupportedReason(
          list,
          protocol: VpnProtocol.awg,
          routesNames: true,
          systemDns: true,
        ),
        RuleUnsupportedReason.namesOnSystemDns,
      );
      expect(
        kindUnsupportedReason(
          list,
          protocol: VpnProtocol.xray,
          routesNames: true,
          keepsRuleLists: false,
        ),
        isNull,
      );
    });

    test('refusing traffic is a direction the WireGuard family also has', () {
      for (final kind in [RuleKind.ip, RuleKind.domain, RuleKind.geoip]) {
        expect(
          kindUnsupportedReason(
            ruleOf(kind, RuleDirection.block),
            protocol: VpnProtocol.awg,
            routesNames: true,
          ),
          isNull,
          reason: 'a refused $kind on AmneziaWG',
        );
      }
    });
  });
  group('a protocol and a port', () {
    FlowCondition? flowOf(String ports, [RuleNetwork? network]) =>
        FlowCondition.of(network: network, ports: parseRulePorts(ports).ranges);

    TrafficRule held(RuleDirection direction) => TrafficRule(
      kind: RuleKind.zone,
      value: 'youtube.com',
      direction: direction,
      flow: flowOf('443', RuleNetwork.udp),
    );

    test('ports read in ascending order whatever order they were typed in', () {
      expect(flowOf('6881-6889, 443')?.portsText, '443,6881-6889');
      expect(flowOf('443', RuleNetwork.udp)?.isQuic, isTrue);
      expect(flowOf('443', RuleNetwork.tcp)?.isQuic, isFalse);
    });

    test('the label names protocols as they are named everywhere', () {
      expect(flowOf('443', RuleNetwork.udp)?.label, 'QUIC');
      expect(flowOf('443', RuleNetwork.tcp)?.label, 'TCP 443');
      expect(flowOf('6881-6889')?.label, 'TCP/UDP 6881-6889');
      expect(flowOf('', RuleNetwork.udp)?.label, 'UDP');
    });

    test(
      'empty ports are any port, and no network with them is no condition',
      () {
        expect(parseRulePorts('  ').isValid, isTrue);
        expect(flowOf(''), isNull);
        expect(flowOf('', RuleNetwork.tcp)?.toString(), 'tcp/');
      },
    );

    test('a port outside the range or a reversed run is refused', () {
      expect(parseRulePorts('0').problem, isNotNull);
      expect(parseRulePorts('65536').problem, isNotNull);
      expect(parseRulePorts('9000-8000').problem, isNotNull);
    });

    test('the same value under a condition and without one are two rules', () {
      const plain = TrafficRule(
        kind: RuleKind.zone,
        value: 'youtube.com',
        direction: RuleDirection.tunnel,
      );
      final refused = held(RuleDirection.block);
      expect(refused == plain, isFalse);
      expect({plain, refused}, hasLength(2));
      expect(refused == held(RuleDirection.tunnel), isTrue);
    });

    test('XRay and the Android classifier hold to any condition', () {
      for (final direction in RuleDirection.values) {
        expect(
          flowConditionActs(
            held(direction),
            protocol: VpnProtocol.xray,
            onDesktop: true,
            routesNames: false,
          ),
          isTrue,
          reason: '$direction on XRay',
        );
        expect(
          flowConditionActs(
            held(direction),
            protocol: VpnProtocol.awg,
            onDesktop: false,
            routesNames: true,
          ),
          isTrue,
          reason: '$direction on the Android classifier',
        );
      }
    });

    test(
      'the desktop WireGuard family holds a condition only to a refusal',
      () {
        expect(
          {
            for (final direction in RuleDirection.values)
              direction: ruleUnsupportedReason(
                held(direction),
                protocol: VpnProtocol.awg,
                onDesktop: true,
                routesNames: true,
                flowConditions: true,
              ),
          },
          {
            RuleDirection.tunnel: RuleUnsupportedReason.flowNotRoutable,
            RuleDirection.bypass: RuleUnsupportedReason.flowNotRoutable,
            RuleDirection.bypassDpi: RuleUnsupportedReason.flowNotRoutable,
            RuleDirection.block: null,
          },
        );
      },
    );

    test('a protocol that only routes holds no condition at all', () {
      expect(
        ruleUnsupportedReason(
          held(RuleDirection.block),
          protocol: VpnProtocol.openVpn,
          onDesktop: false,
          routesNames: true,
          flowConditions: true,
        ),
        RuleUnsupportedReason.flowNotRoutable,
      );
    });

    test('switched off, a condition is said to be so before anything else', () {
      expect(
        ruleUnsupportedReason(
          held(RuleDirection.block),
          protocol: VpnProtocol.xray,
          onDesktop: false,
          routesNames: true,
          flowConditions: false,
        ),
        RuleUnsupportedReason.flowSwitchedOff,
      );
    });
  });
  group('the order rules read in', () {
    TrafficRule rule(RuleKind kind, String value) =>
        TrafficRule(kind: kind, value: value, direction: RuleDirection.tunnel);

    List<String> sorted(List<TrafficRule> rules) =>
        ([...rules]..sort(compareRules)).map((entry) => entry.value).toList();

    test('addresses go by their numbers', () {
      expect(
        sorted([
          rule(RuleKind.ip, '11.231.193.22'),
          rule(RuleKind.ip, '1.1.1.1'),
          rule(RuleKind.ip, '8.8.8.8'),
        ]),
        ['1.1.1.1', '8.8.8.8', '11.231.193.22'],
      );
    });

    test('names go by their letters', () {
      expect(
        sorted([
          rule(RuleKind.domain, 'zeta.example'),
          rule(RuleKind.domain, 'alpha.example'),
        ]),
        ['alpha.example', 'zeta.example'],
      );
    });

    test('the kinds fall into blocks', () {
      final ordered = [
        ...[
          rule(RuleKind.domain, 'alpha.example'),
          rule(RuleKind.ip, '9.9.9.9'),
          rule(RuleKind.zone, 'ru'),
          rule(RuleKind.ip, '1.1.1.1'),
        ],
      ]..sort(compareRules);

      expect(ordered.map((entry) => entry.kind).toList(), [
        RuleKind.ip,
        RuleKind.ip,
        RuleKind.domain,
        RuleKind.zone,
      ]);
      expect(ordered.first.value, '1.1.1.1');
    });

    test('a name is ordered by the form it is shown in', () {
      expect(
        sorted([rule(RuleKind.zone, 'xn--p1ai'), rule(RuleKind.zone, 'com')]),
        ['com', 'xn--p1ai'],
      );
    });
  });
}
