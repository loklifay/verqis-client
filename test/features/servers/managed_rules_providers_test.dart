import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/managed_rules.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/managed_rules_providers.dart';
import 'package:verqis_client/features/servers/provider_rules_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const ManagedRulesSource _source = ManagedRulesSource(
  address: '10.8.1.0',
  port: 8453,
);

Server _server({ManagedRulesSource? source = _source}) => Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [
    ContainerConfig(
      containerName: DockerContainer.awg2.wireName,
      protocolConfig: OpaqueProtocolConfig(
        server: const {},
        client: const {},
        protocolName: DockerContainer.awg2.protocol.wireName,
      ),
      managedRules: source,
    ),
  ],
);

final Map<String, Object?> _session = <String, Object?>{
  ConfigKeys.sessionServerId: 'a',
  ConfigKeys.sessionContainer: DockerContainer.awg2.wireName,
};

const String _bypassRu =
    '{"version":1,"rules":[{"kind":"zone","value":"example.ru",'
    '"direction":"bypass"}]}';

void main() {
  late FakeTunnelChannel channel;
  late List<Uri> asked;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    asked = [];
  });

  tearDown(() async => channel.dispose());

  Future<ProviderContainer> start({
    required String? answer,
    Server? server,
  }) async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        secureStoreProvider.overrideWith((ref) async => InMemorySecureStore()),
        providerRulesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        receivedProviderRulesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        sessionSettledProvider.overrideWithValue(true),
        managedRulesFetchProvider.overrideWithValue((uri) async {
          asked.add(uri);
          return answer;
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(server ?? _server());
    container.read(runningTunnelConfigProvider.notifier).started(_session);
    return container;
  }

  List<TrafficRule> inForce(ProviderContainer container, String serverId) =>
      switch (container.read(ruleSetsOfServerProvider(serverId))) {
        Success(:final value) => value,
        Failure(:final failure) => fail('refused: $failure'),
      };

  ProviderRulesState? held(ProviderContainer container) => container
      .read(providerRulesControllerProvider)
      .value?[const ServerRuleSet('a').key];

  test('a set the server answers waits for the person', () async {
    final container = await start(answer: _bypassRu);

    final offer = await container.read(managedRulesArrivalProvider.future);

    expect(asked, [Uri.parse('http://10.8.1.0:8453/rules')]);
    expect(offer?.serverId, 'a');
    expect(held(container)?.waiting?.rules.single.value, 'example.ru');
    expect(inForce(container, 'a'), isEmpty);
  });

  test('an accepted set acts on that server alone', () async {
    final container = await start(answer: _bypassRu);
    await container.read(managedRulesArrivalProvider.future);

    await container
        .read(providerRulesControllerProvider.notifier)
        .accept(
          const ServerRuleSet('a').key,
          held(container)?.waiting ?? fail('no version waits'),
        );

    expect(inForce(container, 'a').single.direction, RuleDirection.bypass);
    expect(inForce(container, 'b'), isEmpty);
  });

  test('the version already waiting is not offered again', () async {
    final container = await start(answer: _bypassRu);
    await container.read(managedRulesArrivalProvider.future);

    container.invalidate(managedRulesArrivalProvider);

    expect(await container.read(managedRulesArrivalProvider.future), isNull);
    expect(asked, hasLength(2));
  });

  test('a silent server changes nothing held', () async {
    final container = await start(answer: null);

    expect(await container.read(managedRulesArrivalProvider.future), isNull);
    expect(held(container), isNull);
  });

  test('a key without the mark asks nothing', () async {
    final container = await start(
      answer: _bypassRu,
      server: _server(source: null),
    );

    expect(await container.read(managedRulesArrivalProvider.future), isNull);
    expect(asked, isEmpty);
  });
}
