import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/data/traffic/rule_translation.dart';
import 'package:verqis_client/data/tunnel/tunnel_config_codec.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/local_session.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/domain/traffic/dpi_auto_name.dart';
import 'package:verqis_client/domain/traffic/dpi_network_rungs.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../config/config_fixtures.dart';

Map<String, Object?> _config(Result<Map<String, Object?>> result) =>
    switch (result) {
      Success(:final value) => value,
      Failure(:final failure) => fail('expected a config, got $failure'),
    };

AppFailure _failure(Result<Map<String, Object?>> result) => switch (result) {
  Success(:final value) => fail('expected a refusal, got $value'),
  Failure(:final failure) => failure,
};

TrafficPolicy _policy({
  RuleDirection defaultDirection = RuleDirection.tunnel,
  List<TrafficRule> rules = const [],
}) => TrafficPolicy(
  rulesEnabled: true,
  defaultDirection: defaultDirection,
  rules: rules,
);

TrafficRule _rule(RuleDirection direction, {String value = 'example.com'}) =>
    TrafficRule(kind: RuleKind.domain, value: value, direction: direction);

void main() {
  test('the record is the container the registry names', () {
    expect(
      localSessionServer.containers.single.containerName,
      DockerContainer.local.wireName,
    );
    expect(localSessionServer.defaultContainer?.isConnectable, isTrue);
    expect(localSessionServer.isLocalSession, isTrue);
  });

  test('the config names the protocol and carries no server', () {
    final config = _config(
      buildTunnelConfig(localSessionServer, routesNames: true),
    );

    expect(config[ConfigKeys.protocol], 'local');
    expect(config[ConfigKeys.hostName], '');
    expect(config['local_config_data'], isEmpty);
  });

  test('a size named in the settings reaches the interface', () {
    final config = _config(
      buildTunnelConfig(localSessionServer, routesNames: true, mtu: 1280),
    );

    expect(
      (config['local_config_data']! as Map<String, Object?>)[ConfigKeys.mtu],
      '1280',
    );
  });

  test('the default direction becomes past the tunnel', () {
    final config = _config(
      buildTunnelConfig(
        localSessionServer,
        routesNames: true,
        policy: _policy(rules: [_rule(RuleDirection.bypassDpi)]),
      ),
    );

    expect(config[SplitTunnelKeys.defaultDirection], 'bypass');
  });

  test('a rule pointing into the tunnel is refused', () {
    final failure = _failure(
      buildTunnelConfig(
        localSessionServer,
        routesNames: true,
        policy: _policy(
          defaultDirection: RuleDirection.bypass,
          rules: [_rule(RuleDirection.tunnel)],
        ),
      ),
    );

    expect(failure, const ConfigFailure(ConfigFailureReason.rulesNeedTunnel));
  });

  test('a rule that is switched off is not a rule that needs a tunnel', () {
    final policy = TrafficPolicy(
      rulesEnabled: true,
      defaultDirection: RuleDirection.bypass,
      rules: [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'example.com',
          direction: RuleDirection.tunnel,
          enabled: false,
        ),
      ],
    );

    expect(rulesNeedingATunnel(policy), isEmpty);
    expect(
      buildTunnelConfig(localSessionServer, routesNames: true, policy: policy),
      isA<Success<Map<String, Object?>>>(),
    );
  });

  test('the bypass strategy travels when a rule points that way', () {
    const strategy = DpiStrategy(tls: DpiStream(split: ['midsld']));

    final withBypass = _config(
      buildTunnelConfig(
        localSessionServer,
        routesNames: true,
        policy: _policy(
          defaultDirection: RuleDirection.bypass,
          rules: [_rule(RuleDirection.bypassDpi)],
        ),
        dpiStrategy: strategy,
      ),
    );
    final withoutBypass = _config(
      buildTunnelConfig(
        localSessionServer,
        routesNames: true,
        policy: _policy(
          defaultDirection: RuleDirection.bypass,
          rules: [_rule(RuleDirection.bypass)],
        ),
        dpiStrategy: strategy,
      ),
    );

    expect(withBypass[DpiKeys.bypass], isNotNull);
    expect(withoutBypass[DpiKeys.bypass], isNull);
  });

  /// Without a default written in, the router reads «into the tunnel» and refuses.
  test('a policy with no rules still says which way everything goes', () {
    final config = _config(
      buildTunnelConfig(localSessionServer, routesNames: true),
    );

    expect(config[SplitTunnelKeys.defaultDirection], 'bypass');
  });

  test(
    'the names answered here travel with a resolver to ask for the rest',
    () {
      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          policy: TrafficPolicy(
            dnsRecords: const [
              DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40'),
            ],
          ),
        ),
      );

      expect(config['dnsRecords'], [
        {'name': 'api.stand.example', 'ipv4': '192.0.2.40'},
      ]);
      expect(config['dns1'], isNotEmpty);
    },
  );

  group('the bypass of everything', () {
    Map<String, Object?> configWith({required bool everything}) => _config(
      buildTunnelConfig(
        localSessionServer,
        routesNames: true,
        dpiStrategy: const DpiStrategy(tls: DpiStream(split: ['midsld'])),
        bypassEverything: everything,
      ),
    );

    test('writes every unnamed flow with the bypass', () {
      final config = configWith(everything: true);

      expect(config[SplitTunnelKeys.defaultDirection], 'bypassDpi');
      expect(config[DpiKeys.bypass], isNotNull);
    });

    test('leaves the session alone while it is off', () {
      final config = configWith(everything: false);

      expect(config[SplitTunnelKeys.defaultDirection], 'bypass');
      expect(
        config[DpiKeys.bypass],
        isNull,
        reason: 'a strategy nothing points at is a document nobody opens',
      );
    });

    test('says nothing about a session that has a tunnel', () {
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: amneziaServerJson()),
          routesNames: true,
          policy: _policy(rules: [_rule(RuleDirection.bypass)]),
          dpiStrategy: const DpiStrategy(tls: DpiStream(split: ['midsld'])),
          bypassEverything: true,
        ),
      );

      expect(config[SplitTunnelKeys.defaultDirection], 'tunnel');
    });
  });

  group('the list the session learns', () {
    test('travels with the names an earlier session found', () {
      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          autoBypassNames: const [DpiAutoName('blocked.example')],
        ),
      );

      expect(config[DpiKeys.autoList], [
        {DpiKeys.autoName: 'blocked.example'},
      ]);
    });

    test('carries the set each name reached, on its path and from where', () {
      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          autoBypassNames: const [
            DpiAutoName('blocked.example', rung: 2),
            DpiAutoName(
              'blocked.example',
              rung: 1,
              strategy: 'mark',
              path: '6t',
              source: 'race',
            ),
          ],
        ),
      );

      expect(config[DpiKeys.autoList], [
        {DpiKeys.autoName: 'blocked.example', DpiKeys.autoRung: 2},
        {
          DpiKeys.autoName: 'blocked.example',
          DpiKeys.autoRung: 1,
          DpiKeys.autoPath: '6t',
          DpiKeys.autoStrategy: 'mark',
          DpiKeys.autoSource: 'race',
        },
      ]);
    });

    test('carries a freeze, so the next session keeps the mark', () {
      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          autoBypassNames: const [
            DpiAutoName('frozen.example', path: '4t', frozen: true),
          ],
        ),
      );

      expect(config[DpiKeys.autoList], [
        {
          DpiKeys.autoName: 'frozen.example',
          DpiKeys.autoPath: '4t',
          DpiKeys.autoFrozen: true,
        },
      ]);
    });

    test('carries the rungs of each network, and none without learning', () {
      final rungs = DpiNetworkRungs([
        DpiNetworkRung(
          network: const NetworkFingerprint(
            transport: NetworkTransport.wifi,
            subnet: '192.168.1.0/24',
            gateway: '192.168.1.1',
          ),
          names: const [DpiAutoName('blocked.example', rung: -1)],
          updatedAt: DateTime(2026, 11, 6),
        ),
      ]);
      final learning = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          autoBypassNames: const [DpiAutoName('blocked.example', rung: 2)],
          networkRungs: rungs,
        ),
      );
      final notLearning = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          networkRungs: rungs,
        ),
      );

      expect(learning[DpiKeys.networkRungs], [
        {
          'transport': 'wifi',
          'subnet': '192.168.1.0/24',
          'gateway': '192.168.1.1',
          'names': [
            {DpiKeys.autoName: 'blocked.example', DpiKeys.autoRung: -1},
          ],
        },
      ]);
      expect(notLearning.containsKey(DpiKeys.networkRungs), isFalse);
    });

    test('carries the sets to climb only when there are any', () {
      final without = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          autoBypassNames: const [DpiAutoName('blocked.example')],
        ),
      );
      expect(without.containsKey(DpiKeys.climb), isFalse);

      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          autoBypassNames: const [DpiAutoName('blocked.example')],
          dpiClimb: [DpiPreset.name.strategy, DpiPreset.fake.strategy],
          dpiClimbMarks: const ['name', 'fake'],
        ),
      );

      expect(config[DpiKeys.climb], [
        encodeDpiStrategy(DpiPreset.name.strategy),
        encodeDpiStrategy(DpiPreset.fake.strategy),
      ]);
      expect(config[DpiKeys.climbMarks], [
        'name',
        'fake',
      ], reason: 'a learned rung follows its set when the climb is reordered');
    });

    test('is empty rather than absent where nothing was learned yet', () {
      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          autoBypassNames: const [],
        ),
      );

      expect(
        config[DpiKeys.autoList],
        isEmpty,
        reason: 'an empty list says «learn, starting from nothing»',
      );
    });

    test('is absent where nobody asked for one', () {
      final config = _config(
        buildTunnelConfig(localSessionServer, routesNames: true),
      );

      expect(
        config[DpiKeys.autoList],
        isNull,
        reason: 'the absence is what tells the router to learn nothing',
      );
    });

    test('brings the strategy with it, before anything is learned', () {
      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          dpiStrategy: const DpiStrategy(tls: DpiStream(split: ['midsld'])),
          autoBypassNames: const [],
        ),
      );

      expect(
        config[DpiKeys.bypass],
        isNotNull,
        reason: 'the flow after the one that found a name is written with it',
      );
    });

    test('is not offered to a session that has a tunnel', () {
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: amneziaServerJson()),
          routesNames: true,
          policy: _policy(rules: [_rule(RuleDirection.bypass)]),
          autoBypassNames: const [DpiAutoName('blocked.example')],
        ),
      );

      expect(
        config[DpiKeys.autoList],
        isNull,
        reason:
            'a name that answers nothing there says something about the tunnel',
      );
    });
  });

  group('the names written by hand', () {
    const midsld = DpiStrategy(tls: DpiStream(split: ['midsld']));

    List<Object?> rulesOf(Map<String, Object?> config) =>
        config[SplitTunnelKeys.domainRules]! as List<Object?>;

    test('go as zones with the bypass, and bring the strategy', () {
      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          dpiStrategy: midsld,
          manualBypassNames: const ['blocked.example'],
        ),
      );

      expect(
        rulesOf(config),
        contains(
          equals(<String, Object?>{
            'kind': 'zone',
            'value': 'blocked.example',
            'direction': 'bypassDpi',
          }),
        ),
      );
      expect(config[DpiKeys.bypass], isNotNull);
    });

    test('act in a session that learns nothing', () {
      final config = _config(
        buildTunnelConfig(
          localSessionServer,
          routesNames: true,
          dpiStrategy: midsld,
          manualBypassNames: const ['blocked.example'],
        ),
      );

      expect(config[DpiKeys.autoList], isNull);
      expect(rulesOf(config), isNotEmpty);
    });

    test('are not offered to a session that has a tunnel', () {
      final config = _config(
        buildTunnelConfig(
          decodeServer(id: 'a', json: amneziaServerJson()),
          routesNames: true,
          dpiStrategy: midsld,
          manualBypassNames: const ['blocked.example'],
        ),
      );

      expect(
        rulesOf(config).where(
          (rule) =>
              (rule! as Map<String, Object?>)['value'] == 'blocked.example',
        ),
        isEmpty,
        reason: 'there the rules say where a name goes',
      );
    });
  });

  test('the desktop refuses a session that has no engine for it', () {
    final failure = _failure(
      buildTunnelConfig(localSessionServer, onDesktop: true),
    );

    expect(
      failure,
      const ConfigFailure(ConfigFailureReason.unsupportedProtocol),
    );
  });
}
