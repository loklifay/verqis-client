import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/mcp/mcp_server.dart';
import 'package:verqis_client/cli/mcp/mcp_tools.dart';
import 'package:verqis_client/cli/runner.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/settings/mcp_access_repository.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/settings/logging_lifetime.dart';
import 'package:verqis_client/domain/settings/mcp_access.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

import '../../data/config/config_fixtures.dart';
import '../cli_fixture.dart';

void main() {
  late CliFixture fixture;

  setUp(() => fixture = CliFixture());

  tearDown(() => fixture.close());

  /// The secret of a token of [level], with access switched [enabled].
  Future<String> grant(McpLevel level, {bool enabled = true}) async {
    final issued = issueMcpToken(
      McpAccess(enabled: enabled),
      name: 'Claude Code',
      level: level,
      now: DateTime.utc(2026, 10, 23),
    );
    await fixture.workspace.mcp.save(issued.access);
    return issued.secret;
  }

  /// Runs `verqis mcp` over [requests] and answers by id.
  Future<Map<Object?, Map<String, Object?>>> serve(
    List<Map<String, Object?>> requests, {
    String? token,
  }) async {
    final out = StringBuffer();
    final code = await runCliWith(
      const ['mcp'],
      workspace: fixture.workspace,
      out: out,
      errors: StringBuffer(),
      openConsole: () => null,
      systemLanguage: 'en',
      input: Stream.value(
        utf8.encode(
          [for (final request in requests) jsonEncode(request)].join('\n'),
        ),
      ),
      environment: {mcpTokenVariable: ?token},
    );
    expect(code, 0);
    return {
      for (final line in const LineSplitter().convert(out.toString()))
        if (jsonDecode(line) case final Map<String, Object?> answer)
          answer['id']: answer,
    };
  }

  Map<String, Object?> call(
    int id,
    String tool, [
    Map<String, Object?>? arguments,
  ]) => <String, Object?>{
    'jsonrpc': '2.0',
    'id': id,
    'method': 'tools/call',
    'params': {'name': tool, 'arguments': ?arguments},
  };

  const Map<String, Object?> list = {
    'jsonrpc': '2.0',
    'id': 1,
    'method': 'tools/list',
  };

  Map<String, Object?> resultOf(Map<String, Object?>? answer) =>
      answer!['result']! as Map<String, Object?>;

  List<Object?> namesOf(Map<String, Object?>? answer) => [
    for (final tool in resultOf(answer)['tools']! as List)
      (tool as Map)['name'],
  ];

  test('nothing is served while access is off', () async {
    final token = await grant(McpLevel.settings, enabled: false);

    final answers = await serve([list], token: token);

    expect(
      answers[1]!['error'],
      containsPair('message', contains('MCP is off')),
    );
  });

  test('nothing is served without a token Verqis issued', () async {
    await grant(McpLevel.settings);

    final missing = await serve([list]);
    final foreign = await serve([list], token: 'vqmcp_not-one-of-ours');

    expect(missing[1]!['error'], containsPair('message', contains('No token')));
    expect(foreign[1]!['error'], containsPair('message', contains('revoked')));
  });

  test('a reading token sees no tool that changes anything', () async {
    final token = await grant(McpLevel.read);

    final names = namesOf((await serve([list], token: token))[1]);

    expect(
      names,
      containsAll(['get_status', 'list_servers', 'run_network_check']),
    );
    expect(names, isNot(contains('connect')));
    expect(names, isNot(contains('set_setting')));
  });

  test('the first call marks the token used', () async {
    final token = await grant(McpLevel.read);

    await serve([list], token: token);

    final access = switch (await fixture.workspace.mcp.load()) {
      Success(:final value) => value,
      Failure(:final failure) => throw failure,
    };
    expect(access.tokens.single.lastUsedAt, isNotNull);
  });

  group(
    'marking the token used does not undo what the window wrote meanwhile',
    () {
      Future<McpAccess> stored() async =>
          switch (await fixture.workspace.mcp.load()) {
            Success(:final value) => value,
            Failure(:final failure) => throw failure,
          };

      for (final (written, change) in <(String, McpAccess Function(McpAccess))>[
        (
          'a revocation',
          (access) => access.withoutToken(access.tokens.single.id),
        ),
        ('access turned off', (access) => access.copyWith(enabled: false)),
      ]) {
        test(written, () async {
          final secret = await grant(McpLevel.read);
          final changed = change(await stored());
          // The clock is read between the check and the mark.
          final gate = McpGate(
            fixture.workspace,
            secret,
            now: () {
              unawaited(fixture.workspace.mcp.save(changed));
              return DateTime.utc(2026, 11, 14);
            },
          );

          expect(await gate(), isA<McpGranted>());
          expect(await gate(), isA<McpRefused>());
        });
      }
    },
  );

  test('servers are listed by name and never by address', () async {
    final token = await grant(McpLevel.read);

    final answer = (await serve([call(2, 'list_servers')], token: token))[2];

    final text = jsonEncode(resultOf(answer));
    expect(text, contains('Home'));
    expect(text, isNot(contains('203.0.113')));
  });

  test('the network check runs without a tunnel and says so', () async {
    final token = await grant(McpLevel.read);

    final answer = (await serve([
      call(2, 'run_network_check'),
    ], token: token))[2];

    final result = resultOf(answer);
    expect(result['isError'], isFalse);
    expect(
      result['structuredContent'],
      containsPair('server', {'result': 'noSession', 'verdict': 'skipped'}),
    );
  });

  group('the network check asks about the session that is up', () {
    /// [session] is up while `home` with [saved] as its container is the saved
    /// choice. Answers the check's steps and what the resolvers were asked.
    Future<(Map<String, Object?>, List<Object?>)> checked({
      required Map<String, Object?>? session,
      required String saved,
      Map<String, Object?>? proxy,
    }) async {
      await fixture.serverStore.save({
        ...twoServers(),
        StorageKeys.serversList: <Object?>[
          for (final (id, name) in [('home', 'Home'), ('office', 'Office')])
            twoContainerServerJson(name: name, defaultContainer: saved)
              ..[storedServerIdKey] = id,
        ],
      });
      fixture.service
        ..state = {
          'state': 'connected',
          'connectedForMillis': 1000,
          'session': ?session,
          'proxy': ?proxy,
        }
        ..resolverProbe = {'answered': true};
      final token = await grant(McpLevel.read);
      final answer = (await serve([
        call(2, 'run_network_check'),
      ], token: token))[2];
      return (
        resultOf(answer)['structuredContent']! as Map<String, Object?>,
        [
          for (final request in fixture.service.requests)
            if (request['method'] == ServiceProtocol.methodProbeResolver)
              request['params'],
        ],
      );
    }

    Map<String, Object?> session(
      String container,
      String protocol, {
      String? resolver,
    }) => {
      'serverId': 'office',
      'container': container,
      'protocol': protocol,
      if (resolver != null) 'resolver': {'address': resolver},
    };

    test('of XRay where AmneziaWG is saved, by its own resolver', () async {
      final (steps, asked) = await checked(
        saved: 'amnezia-awg',
        session: session('amnezia-xray', 'xray', resolver: '9.9.9.9'),
      );

      expect(steps['udp'], {'result': 'carried', 'verdict': 'passed'});
      expect(
        asked,
        unorderedEquals([
          {'address': '9.9.9.9', 'datagram': false},
          {'address': '9.9.9.9', 'datagram': true},
        ]),
      );
    });

    test('of AmneziaWG where XRay is saved, with no question', () async {
      final (steps, asked) = await checked(
        saved: 'amnezia-xray',
        session: session('amnezia-awg', 'awg', resolver: '9.9.9.9'),
      );

      expect(steps, isNot(contains('udp')));
      expect(asked, isEmpty);
    });

    for (final (unnamed, up) in [
      ('its resolver', session('amnezia-xray', 'xray')),
      ('nothing', null),
    ]) {
      test('and leaves out what it cannot match: $unnamed', () async {
        final (steps, asked) = await checked(
          saved: 'amnezia-xray',
          session: up,
        );

        expect(steps['udp'], {'result': 'notAsked', 'verdict': 'skipped'});
        expect(asked, isEmpty);
      });
    }

    for (final (port, exit) in [
      (null, 'noAccess'),
      ('127.0.0.1:41080', 'proxyMode'),
    ]) {
      test('through its own port, not the saved one: $port', () async {
        await fixture.workspace.proxy.save(
          ProxyProfile(
            mode: port == null ? ProxyMode.loopback : ProxyMode.off,
            port: 10808,
          ),
        );

        final (steps, _) = await checked(
          saved: 'amnezia-awg',
          session: session('amnezia-xray', 'xray', resolver: '9.9.9.9'),
          proxy: port == null ? null : {'listening': port},
        );

        expect((steps['exit']! as Map)['result'], exit);
      });
    }
  });

  test('the snapshot names no address of a server', () async {
    final token = await grant(McpLevel.read);

    final answer = (await serve([
      call(2, 'get_diagnostics_snapshot'),
    ], token: token))[2];

    final text = jsonEncode(resultOf(answer)['content']);
    expect(text, contains('Verqis'));
    expect(text, isNot(contains('203.0.113.10')));
  });

  for (final (name, age, lifetime, told) in [
    ('within its lifetime', const Duration(days: 13), null, true),
    ('past its lifetime', const Duration(days: 15), null, false),
    (
      'kept with no end',
      const Duration(days: 400),
      LoggingLifetime.unlimited,
      true,
    ),
  ]) {
    test(
      'the snapshot ${told ? 'carries' : 'leaves out'} a log $name',
      () async {
        final token = await grant(McpLevel.read);
        fixture.service.log = ['control line'];
        fixture.workspace.preferences.update((entries) {
          entries[loggingEnabledKey] = true;
          entries[loggingSinceKey] = DateTime.now()
              .subtract(age)
              .toIso8601String();
          if (lifetime != null) entries[loggingLifetimeKey] = lifetime.name;
        });

        final answer = (await serve([
          call(2, 'get_diagnostics_snapshot'),
        ], token: token))[2];

        expect(
          jsonEncode(resultOf(answer)['content']).contains('control line'),
          told,
        );
      },
    );
  }

  group('a settings token', () {
    test('changes a setting the window reads', () async {
      final token = await grant(McpLevel.settings);

      final answer = (await serve([
        call(2, 'set_setting', {'name': 'ipv6', 'value': 'bypass'}),
      ], token: token))[2];

      expect(resultOf(answer)['isError'], isFalse);
      expect(fixture.workspace.preferences.read()[ipv6Key], 'bypass');
    });

    test('is told when a setting could not be written', () async {
      final token = await grant(McpLevel.settings);
      Directory(fixture.workspace.preferences.file.path).createSync();

      final answer = (await serve([
        call(2, 'set_setting', {'name': 'ipv6', 'value': 'bypass'}),
      ], token: token))[2];

      expect(resultOf(answer)['isError'], isTrue);
    });

    test('is told what a setting may be', () async {
      final token = await grant(McpLevel.settings);

      final answer = (await serve([
        call(2, 'set_setting', {'name': 'mtu', 'value': 70000}),
      ], token: token))[2];

      expect(resultOf(answer)['isError'], isTrue);
      expect(fixture.workspace.preferences.read()[mtuKey], isNull);
    });

    test('adds and removes a rule', () async {
      final token = await grant(McpLevel.settings);

      await serve([
        call(2, 'add_rule', {'value': 'example.ru', 'direction': 'bypass'}),
      ], token: token);
      final added = switch (await fixture.workspace.traffic.load()) {
        Success(:final value) => value,
        Failure() => TrafficPolicy.empty,
      };
      await serve([
        call(3, 'remove_rule', {'value': 'example.ru'}),
      ], token: token);
      final removed = switch (await fixture.workspace.traffic.load()) {
        Success(:final value) => value,
        Failure() => TrafficPolicy.empty,
      };

      expect(added.rules.single.kind, RuleKind.zone);
      expect(added.rules.single.direction, RuleDirection.bypass);
      expect(removed.rules, isEmpty);
    });

    test('a rule added again goes the new way from the same place', () async {
      final token = await grant(McpLevel.settings);
      Map<String, Object?> rule(String value, String direction) => {
        'value': value,
        'direction': direction,
      };

      await serve([
        call(2, 'add_rule', rule('example.ru', 'bypass')),
        call(3, 'add_rule', rule('example.com', 'bypass')),
        call(4, 'add_rule', rule('example.ru', 'block')),
      ], token: token);
      final policy = switch (await fixture.workspace.traffic.load()) {
        Success(:final value) => value,
        Failure() => TrafficPolicy.empty,
      };

      expect(policy.rules.map((rule) => (rule.value, rule.direction)), const [
        ('example.ru', RuleDirection.block),
        ('example.com', RuleDirection.bypass),
      ]);
    });

    group('rules of one value held to different flows', () {
      final quic = TrafficRule(
        kind: RuleKind.zone,
        value: 'youtube.com',
        direction: RuleDirection.block,
        flow: FlowCondition.of(
          network: RuleNetwork.udp,
          ports: parseRulePorts('443').ranges,
        ),
      );
      const plain = TrafficRule(
        kind: RuleKind.zone,
        value: 'youtube.com',
        direction: RuleDirection.tunnel,
      );

      Future<List<TrafficRule>> stored() async =>
          switch (await fixture.workspace.traffic.load()) {
            Success(:final value) => value.rules,
            Failure() => const [],
          };

      setUp(() async {
        await fixture.workspace.traffic.update(
          (policy) => policy.copyWith(rules: [plain, quic]),
        );
      });

      test('are listed with the protocol and ports', () async {
        final token = await grant(McpLevel.settings);

        final answer = (await serve([call(2, 'list_rules')], token: token))[2];

        final listed = resultOf(answer)['structuredContent']! as Map;
        expect(listed['rules'], [
          isNot(contains('network')),
          allOf(containsPair('network', 'udp'), containsPair('ports', '443')),
        ]);
        expect(
          (resultOf(answer)['content']! as List).toString(),
          contains('zone youtube.com QUIC → block'),
        );
      });

      test('are not removed together by the value alone', () async {
        final token = await grant(McpLevel.settings);

        final answer = (await serve([
          call(2, 'remove_rule', {'value': 'youtube.com'}),
        ], token: token))[2];

        expect(resultOf(answer)['isError'], isTrue);
        expect(await stored(), [plain, quic]);
      });

      test('are removed one by one by their network and ports', () async {
        final token = await grant(McpLevel.settings);

        await serve([
          call(2, 'remove_rule', {
            'value': 'youtube.com',
            'network': 'udp',
            'ports': '443',
          }),
        ], token: token);
        expect(await stored(), [plain]);

        await serve([
          call(3, 'remove_rule', {'value': 'youtube.com', 'ports': ''}),
        ], token: token);
        expect(await stored(), isEmpty);
      });
    });

    test('reads the settings with what each may be', () async {
      final token = await grant(McpLevel.settings);

      final answer = (await serve([call(2, 'get_settings')], token: token))[2];

      final settings =
          (resultOf(answer)['structuredContent']! as Map)['settings']! as List;
      final ipv6 = settings.cast<Map<Object?, Object?>>().singleWhere(
        (setting) => setting['name'] == 'ipv6',
      );
      expect(ipv6['schema'], isNotNull);
    });

    test('calls asked in one go change the rules in their order', () async {
      final token = await grant(McpLevel.settings);

      final answers = await serve([
        call(2, 'add_rule', {'value': 'example.ru', 'direction': 'bypass'}),
        call(3, 'set_rules', {'enabled': false, 'defaultDirection': 'bypass'}),
        call(4, 'set_rules', {'defaultDirection': 'sideways'}),
        call(5, 'list_rules'),
      ], token: token);

      expect(resultOf(answers[3])['isError'], isFalse);
      expect(
        '${resultOf(answers[3])['content']}',
        contains('Rules are off, so everything goes tunnel'),
      );
      expect(resultOf(answers[4])['isError'], isTrue);
      final listed = resultOf(answers[5])['structuredContent']! as Map;
      expect(listed['enabled'], isFalse);
      expect(listed['defaultDirection'], 'bypass');
      expect(listed['rules'], [containsPair('value', 'example.ru')]);
    });

    test('may not turn on the local network bypass the strict kill switch '
        'excludes', () async {
      final token = await grant(McpLevel.settings);
      await fixture.workspace.traffic.update(
        (policy) => policy.copyWith(killSwitch: KillSwitchMode.strict),
      );

      final answer = (await serve([
        call(2, 'set_setting', {'name': 'localNetworkBypass', 'value': true}),
      ], token: token))[2];

      expect(resultOf(answer)['isError'], isTrue);
      expect(fixture.workspace.preferences.read()[localNetworkKey], isNull);
    });

    test('is not given the kill switch', () async {
      final token = await grant(McpLevel.settings);

      final answer = (await serve([
        call(2, 'set_setting', {'name': 'killSwitch', 'value': 'off'}),
      ], token: token))[2];

      expect(resultOf(answer)['isError'], isTrue);
    });
  });

  test('a pause of no whole number of minutes is refused, not run', () async {
    final token = await grant(McpLevel.control);

    final answer = (await serve([
      call(2, 'pause', {'minutes': 0}),
    ], token: token))[2];

    expect(resultOf(answer)['isError'], isTrue);
    expect([
      for (final request in fixture.service.requests) request['method'],
    ], isNot(contains('tunnel.pause')));
  });

  test('a route is not explained without a target or a tunnel', () async {
    final token = await grant(McpLevel.read);

    final answers = await serve([
      call(2, 'explain_route', {'target': 42}),
      call(3, 'explain_route', {'target': 'example.ru'}),
    ], token: token);

    expect(
      jsonEncode(resultOf(answers[2])),
      contains('target is a name or an address'),
    );
    expect(jsonEncode(resultOf(answers[3])), contains('No tunnel is up'));
  });

  group('a route is named by the rules the session runs under', () {
    Future<Object?> explained({required bool flowConditions}) async {
      const work = RuleGroup(id: 'work', name: 'Work');
      fixture.service
        ..state = {'state': 'connected', 'connectedForMillis': 1000}
        ..routeExplanation = {
          'engine': 'service',
          'explanations': [
            {
              'address': '198.51.100.7',
              'direction': 'bypass',
              'reason': 'rule',
              'rule': {'kind': 'ip'},
            },
          ],
        };
      await fixture.workspace.profiles.update(
        (_) => SettingsProfiles(
          profiles: [
            SettingsProfile(
              id: 'p1',
              name: 'Abroad',
              rules: SessionRules(
                rulesEnabled: true,
                groups: const [work],
                rules: [
                  TrafficRule(
                    kind: RuleKind.ip,
                    value: '198.51.100.0/24',
                    direction: RuleDirection.bypass,
                    groupId: work.id,
                    flow: FlowCondition.of(network: RuleNetwork.udp),
                  ),
                ],
              ),
            ),
          ],
          servers: const {'home': 'p1'},
        ),
      );
      fixture.workspace.preferences.update((entries) {
        entries[profilesEnabledKey] = true;
        entries[ruleFlowConditionsKey] = flowConditions;
      });
      final token = await grant(McpLevel.read);
      final answer = (await serve([
        call(2, 'explain_route', {'target': '198.51.100.7'}),
      ], token: token))[2];
      final content = resultOf(answer)['structuredContent']! as Map;
      return ((content['findings'] as List).single as Map)['group'];
    }

    test("the profile's of the server", () async {
      expect(await explained(flowConditions: true), 'Work');
    });

    test('none of the advanced ones while they are switched off', () async {
      expect(await explained(flowConditions: false), isNull);
    });
  });

  test('a control call from a reading token is refused, not run', () async {
    final token = await grant(McpLevel.read);

    final answer = (await serve([call(2, 'disconnect')], token: token))[2];

    expect(resultOf(answer)['isError'], isTrue);
    expect([
      for (final request in fixture.service.requests) request['method'],
    ], isNot(contains('tunnel.stop')));
  });
}
