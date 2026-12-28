import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/traffic/dpi_engine_plan.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/domain/traffic/dpi_service.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/domain/traffic/traffic_selector.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficRule _rule(
  RuleKind kind,
  String value,
  RuleDirection direction, [
  FlowCondition? flow,
]) => TrafficRule(kind: kind, value: value, direction: direction, flow: flow);

FlowCondition? _flow(RuleNetwork? network, [String ports = '']) =>
    FlowCondition.of(network: network, ports: parseRulePorts(ports).ranges);

Map<DpiService, DpiStrategy> _written(List<DpiService> services) =>
    dpiServiceStrategies(services, streamFakeAccepted: true);

final DpiStrategy _split = DpiPreset.name.strategy;

List<Map<String, Object?>> _profiles(Map<String, Object?>? plan) => [
  for (final profile in plan![DpiEngineKeys.profiles]! as List<Object?>)
    profile! as Map<String, Object?>,
];

void main() {
  group('the plan winws2 runs', () {
    test('names the rules with the bypass, zones with their subdomains', () {
      final plan = dpiEnginePlan(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [
            _rule(RuleKind.zone, 'example.com', RuleDirection.bypassDpi),
            _rule(RuleKind.domain, 'www.example.org', RuleDirection.bypassDpi),
            _rule(RuleKind.zone, 'plain.example', RuleDirection.bypass),
            _rule(RuleKind.regex, r'^cdn\d+\.', RuleDirection.bypassDpi),
            _rule(RuleKind.ip, '198.51.100.0/24', RuleDirection.bypassDpi),
          ],
        ),
        strategy: _split,
        services: const {},
        arguments: const [],
      );

      final profile = _profiles(plan).single;
      expect(profile[DpiEngineKeys.names], ['example.com', '^www.example.org']);
      expect(profile[DpiEngineKeys.strategy], encodeDpiStrategy(_split));
    });

    for (final (about, selector, excluded) in [
      (
        'the sites of a selector leading directly are left as they are',
        const TrafficSelector(id: 's', name: 'S', mode: SelectorMode.direct),
        ['plain.example'],
      ),
      (
        'those held to its applications are not, as a list knows no program',
        const TrafficSelector(
          id: 's',
          name: 'S',
          mode: SelectorMode.direct,
          match: SelectorMatch.all,
          appPaths: [r'C:\browser.exe'],
        ),
        <String>[],
      ),
      (
        'a selector that is off leaves nothing out',
        const TrafficSelector(
          id: 's',
          name: 'S',
          enabled: false,
          mode: SelectorMode.direct,
        ),
        <String>[],
      ),
    ]) {
      test(about, () {
        final plan = dpiEnginePlan(
          TrafficPolicy(
            rulesEnabled: true,
            defaultDirection: RuleDirection.bypassDpi,
            rules: [
              _rule(
                RuleKind.zone,
                'plain.example',
                RuleDirection.tunnel,
              ).copyWith(selectorId: 's'),
            ],
            selectors: [selector],
          ),
          strategy: _split,
          services: const {},
          arguments: const [],
        );

        expect(_profiles(plan).single[DpiEngineKeys.excluded], excluded);
      });
    }

    test('asks for nothing without a strategy, arguments or a service', () {
      final plan = dpiEnginePlan(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'a.com', RuleDirection.bypassDpi)],
        ),
        strategy: DpiStrategy.none,
        services: const {},
        arguments: const [],
      );

      expect(plan, isNull);
    });

    test('carries the own arguments with the names written by hand', () {
      final plan = dpiEnginePlan(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'a.com', RuleDirection.bypassDpi)],
        ),
        strategy: DpiStrategy.none,
        services: const {},
        arguments: const ['--lua-desync=fakedsplit:pos=midsld'],
      );

      final profile = _profiles(plan).single;
      expect(profile[DpiEngineKeys.arguments], [
        '--lua-desync=fakedsplit:pos=midsld',
      ]);
      expect(profile.containsKey(DpiEngineKeys.strategy), isFalse);
    });

    test('carries the own ports only where there is an own way', () {
      final policy = TrafficPolicy(
        rulesEnabled: true,
        rules: [_rule(RuleKind.zone, 'a.com', RuleDirection.bypassDpi)],
      );
      const ports = (tcp: ['8443'], udp: <String>[]);

      final profile = _profiles(
        dpiEnginePlan(
          policy,
          strategy: _split,
          services: const {},
          arguments: const [],
          ports: ports,
        ),
      ).single;
      final none = dpiEnginePlan(
        policy,
        strategy: DpiStrategy.none,
        services: const {},
        arguments: const [],
        ports: ports,
      );

      expect(profile[DpiEngineKeys.tcpPorts], ['8443']);
      expect(profile.containsKey(DpiEngineKeys.udpPorts), isFalse);
      expect(none, isNull);
    });

    test('keeps a service on its own strategy under a bypass default', () {
      final plan = dpiEnginePlan(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypassDpi,
          rules: [_rule(RuleKind.zone, 'bank.example', RuleDirection.bypass)],
        ),
        strategy: _split,
        services: _written([DpiService.youtube]),
        arguments: const [],
      );

      final profiles = _profiles(plan);
      expect(profiles.first[DpiEngineKeys.names], contains('youtube.com'));
      expect(profiles.last[DpiEngineKeys.all], isTrue);
      expect(profiles.last[DpiEngineKeys.excluded], ['bank.example']);
    });

    test('leaves a service name the person wrote a rule about to them', () {
      final plan = dpiEnginePlan(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'youtube.com', RuleDirection.bypass)],
        ),
        strategy: DpiStrategy.none,
        services: _written([DpiService.youtube]),
        arguments: const [],
      );

      final names = _profiles(plan).single[DpiEngineKeys.names]! as List;
      expect(names, isNot(contains('youtube.com')));
      expect(names, contains('googlevideo.com'));
    });

    test('recognises a voice call by its first datagram', () {
      final plan = dpiEnginePlan(
        TrafficPolicy(),
        strategy: DpiStrategy.none,
        services: _written([DpiService.discord]),
        arguments: const [],
      );

      expect(plan![DpiEngineKeys.content], [
        for (final match in ['stun', 'discord'])
          <String, Object?>{
            DpiEngineKeys.match: match,
            DpiEngineKeys.strategy: encodeDpiStrategy(
              dpiEngineStrategy(DpiService.discord.strategy),
            ),
          },
      ]);
    });

    test('a policy switched off offers no names of its own', () {
      final plan = dpiEnginePlan(
        TrafficPolicy(
          rules: [_rule(RuleKind.zone, 'a.com', RuleDirection.bypassDpi)],
          defaultDirection: RuleDirection.bypassDpi,
        ),
        strategy: _split,
        services: const {},
        arguments: const [],
      );

      expect(plan, isNull);
    });
  });

  group('of two rules about one name the more specific', () {
    List<Map<String, Object?>> profilesOf(
      List<TrafficRule> rules, {
      DpiStrategy? strategy,
      List<DpiService> services = const [],
    }) => _profiles(
      dpiEnginePlan(
        TrafficPolicy(rulesEnabled: true, rules: rules),
        strategy: strategy ?? _split,
        services: _written(services),
        arguments: const [],
      ),
    );

    test('takes its names out of the zone with the bypass', () {
      final profile = profilesOf([
        _rule(RuleKind.zone, 'example.com', RuleDirection.bypassDpi),
        _rule(RuleKind.domain, 'example.com', RuleDirection.bypass),
        _rule(RuleKind.zone, 'cdn.example.com', RuleDirection.bypass),
        _rule(RuleKind.zone, 'notexample.com', RuleDirection.bypass),
        _rule(RuleKind.zone, 'vpn.example.com', RuleDirection.tunnel),
      ]).single;

      expect(profile[DpiEngineKeys.names], ['example.com']);
      expect(profile[DpiEngineKeys.excluded], [
        '^example.com',
        'cdn.example.com',
      ], reason: 'what enters the tunnel is never captured');
    });

    test('takes its names out of the zone of a service', () {
      for (final (direction, strategy) in [
        (RuleDirection.bypass, _split),
        (RuleDirection.bypassDpi, DpiStrategy.none),
      ]) {
        final profile = profilesOf(
          [_rule(RuleKind.zone, 'music.youtube.com', direction)],
          strategy: strategy,
          services: const [DpiService.youtube],
        ).single;

        expect(profile[DpiEngineKeys.excluded], [
          'music.youtube.com',
        ], reason: direction.name);
      }
    });

    test('is written again inside a name left out', () {
      final profiles = profilesOf([
        _rule(RuleKind.zone, 'a.com', RuleDirection.bypassDpi),
        _rule(RuleKind.zone, 'b.a.com', RuleDirection.bypass),
        _rule(RuleKind.zone, 'c.b.a.com', RuleDirection.bypassDpi),
        _rule(RuleKind.domain, 'd.c.b.a.com', RuleDirection.bypass),
        _rule(RuleKind.zone, 'other.org', RuleDirection.bypassDpi),
      ]);

      expect(
        [
          for (final profile in profiles)
            (profile[DpiEngineKeys.names], profile[DpiEngineKeys.excluded]),
        ].map((each) => '$each'),
        ['([a.com, other.org], [b.a.com])', '([c.b.a.com], [^d.c.b.a.com])'],
      );
    });

    test('is written the way of its own, a service name or one by hand', () {
      final profiles = profilesOf(
        [
          _rule(RuleKind.zone, 'googleapis.com', RuleDirection.bypassDpi),
          _rule(RuleKind.zone, 'm.youtube.com', RuleDirection.bypassDpi),
        ],
        services: const [DpiService.youtube],
      );

      expect(profiles.first[DpiEngineKeys.excluded], [
        '^youtubei.googleapis.com',
        '^jnn-pa.googleapis.com',
      ]);
      expect(profiles.last[DpiEngineKeys.excluded], ['m.youtube.com']);
    });
  });

  group('a rule held to some flows', () {
    Map<String, Object?>? planOf(
      List<TrafficRule> rules, {
      RuleDirection byDefault = RuleDirection.tunnel,
      DpiStrategy? strategy,
      List<DpiService> services = const [],
      DpiEnginePorts ports = standardDpiEnginePorts,
    }) => dpiEnginePlan(
      TrafficPolicy(
        rulesEnabled: true,
        defaultDirection: byDefault,
        rules: rules,
      ),
      strategy: strategy ?? _split,
      services: _written(services),
      arguments: const [],
      ports: ports,
    );

    List<Map<String, Object?>> flowsOf(Map<String, Object?>? plan) => [
      for (final profile in plan?[DpiEngineKeys.flows] as List<Object?>? ?? [])
        profile! as Map<String, Object?>,
    ];

    test('is a profile of those ports and of no plain list', () {
      for (final (flow, tcp, udp) in [
        (_flow(RuleNetwork.udp, '443'), null, ['443']),
        (_flow(RuleNetwork.tcp, '443'), ['443'], null),
        (_flow(RuleNetwork.tcp, '8443'), ['8443'], null),
        (_flow(RuleNetwork.tcp), ['80', '443'], null),
        (_flow(null, '443'), ['443'], ['443']),
      ]) {
        final plan = planOf([
          _rule(RuleKind.zone, 'a.com', RuleDirection.bypassDpi, flow),
        ]);

        expect(_profiles(plan), isEmpty, reason: '$flow');
        expect(flowsOf(plan), [
          {
            DpiEngineKeys.names: ['a.com'],
            DpiEngineKeys.strategy: encodeDpiStrategy(_split),
            DpiEngineKeys.tcpPorts: ?tcp,
            DpiEngineKeys.udpPorts: ?udp,
          },
        ], reason: '$flow');
      }
    });

    test('keeps of a range too wide to capture what is captured anyway', () {
      final plan = planOf(
        [
          _rule(
            RuleKind.zone,
            'a.com',
            RuleDirection.bypassDpi,
            _flow(RuleNetwork.tcp, '400-9000'),
          ),
        ],
        ports: (tcp: const ['8990-9010'], udp: const []),
      );

      expect(flowsOf(plan).single[DpiEngineKeys.tcpPorts], [
        '443',
        '8990-9000',
      ]);
    });

    test('without the bypass is let through ahead of the rest', () {
      final plan = planOf([
        _rule(
          RuleKind.zone,
          'a.com',
          RuleDirection.bypass,
          _flow(RuleNetwork.udp),
        ),
      ], byDefault: RuleDirection.bypassDpi);

      expect(flowsOf(plan), [
        {
          DpiEngineKeys.names: ['a.com'],
          DpiEngineKeys.udpPorts: ['443'],
        },
      ]);
      expect(
        _profiles(plan).single[DpiEngineKeys.excluded],
        isEmpty,
        reason: 'its TCP is still under the default',
      );
    });

    test('yields to a plain rule or a service about a name under it', () {
      final plan = planOf(
        [
          _rule(
            RuleKind.zone,
            'googleapis.com',
            RuleDirection.bypass,
            _flow(RuleNetwork.udp, '443'),
          ),
          _rule(RuleKind.zone, 'plain.googleapis.com', RuleDirection.bypassDpi),
          _rule(RuleKind.zone, 'other.example', RuleDirection.bypassDpi),
        ],
        services: const [DpiService.youtube],
      );

      expect(flowsOf(plan).single[DpiEngineKeys.excluded], [
        'plain.googleapis.com',
        '^youtubei.googleapis.com',
        '^jnn-pa.googleapis.com',
      ]);
    });

    test('goes by the more specific of two, and by the first written', () {
      final plan = planOf([
        _rule(
          RuleKind.zone,
          'a.com',
          RuleDirection.bypassDpi,
          _flow(RuleNetwork.udp),
        ),
        _rule(
          RuleKind.zone,
          'a.com',
          RuleDirection.bypass,
          _flow(RuleNetwork.udp, '443'),
        ),
        _rule(
          RuleKind.domain,
          'www.a.com',
          RuleDirection.bypass,
          _flow(RuleNetwork.udp),
        ),
      ]);

      expect(
        [
          for (final profile in flowsOf(plan))
            (
              profile[DpiEngineKeys.names],
              profile.containsKey(DpiEngineKeys.strategy),
            ),
        ].map((each) => '$each'),
        ['([^www.a.com], false)', '([a.com], true)', '([a.com], false)'],
      );
    });

    test('shares a profile with those of the same flows', () {
      final plan = planOf([
        for (final name in ['a.com', 'b.org'])
          _rule(
            RuleKind.zone,
            name,
            RuleDirection.bypassDpi,
            _flow(RuleNetwork.udp, '443'),
          ),
      ]);

      expect(flowsOf(plan).single[DpiEngineKeys.names], ['a.com', 'b.org']);
    });

    test('asks for nothing where nothing would be written', () {
      for (final direction in RuleDirection.values) {
        final plan = planOf([
          _rule(
            RuleKind.zone,
            'a.com',
            direction,
            _flow(RuleNetwork.udp, '443'),
          ),
        ], strategy: DpiStrategy.none);

        expect(plan, isNull, reason: direction.name);
      }
    });
  });

  group('the plan the service reads', () {
    const fixture = '../verqis-service/internal/zapret/testdata/plan.json';
    final noService = File(fixture).existsSync()
        ? false
        : 'no service beside this repository';

    test('is the one its tests parse', () {
      final plan = dpiEnginePlan(
        TrafficPolicy(
          rulesEnabled: true,
          defaultDirection: RuleDirection.bypassDpi,
          rules: [
            _rule(RuleKind.zone, 'example.com', RuleDirection.bypassDpi),
            _rule(RuleKind.domain, 'www.example.org', RuleDirection.bypassDpi),
            _rule(RuleKind.zone, 'bank.example', RuleDirection.bypass),
            _rule(
              RuleKind.zone,
              'quic.example',
              RuleDirection.bypassDpi,
              _flow(RuleNetwork.udp, '443'),
            ),
            _rule(
              RuleKind.zone,
              'example.com',
              RuleDirection.bypass,
              _flow(RuleNetwork.tcp),
            ),
          ],
        ),
        strategy: DpiPreset.fake.strategy,
        services: _written(DpiService.values),
        arguments: const [],
        ports: (tcp: const ['8443'], udp: const ['8443']),
      );

      expect(
        jsonDecode(jsonEncode({DpiEngineKeys.plan: plan})),
        jsonDecode(File(fixture).readAsStringSync()),
      );
    }, skip: noService);
  });

  group('the names of a service', () {
    test('travel as rules past the tunnel with the bypass', () {
      final policy = withDpiServiceRules(
        TrafficPolicy(
          rulesEnabled: true,
          rules: [_rule(RuleKind.zone, 'youtube.com', RuleDirection.tunnel)],
        ),
        {DpiService.youtube},
      );

      expect(
        policy.rules.where((rule) => rule.value == 'youtube.com'),
        hasLength(1),
      );
      expect(
        policy.rules.firstWhere((rule) => rule.value == 'ytimg.com').direction,
        RuleDirection.bypassDpi,
      );
    });

    test('do not wake a default that was switched off', () {
      final policy = withDpiServiceRules(
        TrafficPolicy(defaultDirection: RuleDirection.bypass),
        {DpiService.discord},
      );

      expect(policy.rulesEnabled, isTrue);
      expect(policy.defaultDirection, RuleDirection.tunnel);
      expect(
        policy.rules.every((rule) => rule.direction == RuleDirection.bypassDpi),
        isTrue,
      );
    });
  });

  group('what winws2 writes of a strategy', () {
    test('leaves out what has no packet-level counterpart', () {
      final written = dpiEngineStrategy(
        const DpiStrategy(
          tls: DpiStream(
            split: ['1'],
            records: ['midsld'],
            outOfBand: true,
            hops: 3,
            delayMillis: 50,
          ),
          maxSegment: 600,
          datagram: DpiFake(payload: DpiFake.copyPayload),
        ),
      );

      expect(written, const DpiStrategy(tls: DpiStream(split: ['1'])));
    });

    test('the search tries each distinct candidate once', () {
      expect(
        dpiEngineCandidates.toSet(),
        hasLength(dpiEngineCandidates.length),
      );
      expect(dpiEngineCandidates.first, DpiStrategy.none);
      expect(
        dpiEngineCandidates.any(
          (candidate) =>
              candidate.tls.records.isNotEmpty || candidate.tls.outOfBand,
        ),
        isFalse,
      );
    });
  });

  group('arguments typed by hand', () {
    test('are split on white space', () {
      expect(
        splitDpiEngineArguments(
          '  --payload=tls_client_hello \n --lua-desync=fake ',
        ),
        ['--payload=tls_client_hello', '--lua-desync=fake'],
      );
    });

    test('are refused where the service would refuse them', () {
      for (final entry in <String, DpiEngineArgumentProblem>{
        '--lua-init=@C:/Users/someone/secret.lua':
            DpiEngineArgumentProblem.option,
        '--blob=x:@C:/Windows/System32/config/SAM':
            DpiEngineArgumentProblem.option,
        '--lua-desync=luaexec:code=os.remove':
            DpiEngineArgumentProblem.function,
        '--lua-desync=fake:fool=dofile':
            DpiEngineArgumentProblem.functionArgument,
        '--lua-desync=circular:iff=cond_lua':
            DpiEngineArgumentProblem.functionArgument,
        "--lua-desync=fake:blob='x'": DpiEngineArgumentProblem.character,
        '--new': DpiEngineArgumentProblem.option,
        '--payload=': DpiEngineArgumentProblem.option,
      }.entries) {
        expect(
          dpiEngineArgumentProblem(entry.key),
          entry.value,
          reason: entry.key,
        );
      }
    });

    test('are taken when they only write packets', () {
      for (final argument in [
        '--filter-l7=tls',
        '--out-range=-s34228',
        '--lua-desync=circular:fails=3',
        '--lua-desync=hostfakesplit:host=google.com:ip_ttl=4:strategy=1',
      ]) {
        expect(dpiEngineArgumentProblem(argument), isNull, reason: argument);
      }
    });
  });
  group('ports typed by hand', () {
    test('are split on commas and white space', () {
      expect(splitDpiEnginePorts(' 8443,9000-9010  8080 '), [
        '8443',
        '9000-9010',
        '8080',
      ]);
    });

    test('are refused where the service would refuse them', () {
      for (final entry in [
        '0',
        '65536',
        '443-80',
        '1-65535',
        '1000-1256',
        'http',
        '-1',
      ]) {
        expect(dpiEnginePortsFit([entry]), isFalse, reason: entry);
      }
      expect(
        dpiEnginePortsFit([for (var port = 1; port <= 17; port++) '$port']),
        isFalse,
      );
      expect(dpiEnginePortsFit(['8443', '1000-1255']), isTrue);
    });
  });
}
