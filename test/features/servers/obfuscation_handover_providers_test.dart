import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/obfuscation_handover_codec.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/subscription/managed_rules_fetch.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/obfuscation_handover.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/obfuscation_handover_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const ObfuscationSource _source = ObfuscationSource(
  address: '10.8.1.0',
  port: 8453,
);

const Map<String, String> _next = {
  ConfigKeys.junkPacketCount: '9',
  ConfigKeys.junkPacketMinSize: '16',
  ConfigKeys.junkPacketMaxSize: '64',
};

Server _server({
  ObfuscationSource? source = _source,
  SecondObfuscation? second,
}) => Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [
    ContainerConfig(
      containerName: DockerContainer.awg2.wireName,
      protocolConfig: const AwgProtocolConfig(
        server: {},
        client: {ConfigKeys.junkPacketCount: '4'},
      ),
      obfuscationSource: source,
      secondObfuscation: second,
    ),
  ],
);

final Map<String, Object?> _session = <String, Object?>{
  ConfigKeys.sessionServerId: 'a',
  ConfigKeys.sessionContainer: DockerContainer.awg2.wireName,
};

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
    required ResponderAnswer answer,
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
        sessionSettledProvider.overrideWithValue(true),
        obfuscationFetchProvider.overrideWithValue((uri) async {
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

  SecondObfuscation? second(ProviderContainer container) => container
      .read(serversControllerProvider)
      .value
      ?.servers
      .single
      .containers
      .single
      .secondObfuscation;

  test('a prepared set becomes the second one of its container', () async {
    final container = await start(
      answer: ResponderFound(preparedObfuscationDocument(_next)),
    );

    await container.read(obfuscationArrivalProvider.future);

    expect(asked, [Uri.parse('http://10.8.1.0:8453/obfuscation/amnezia-awg2')]);
    expect(
      second(container),
      const SecondObfuscation(settings: _next, prepared: true),
    );
  });

  test('a withdrawn set is forgotten', () async {
    final container = await start(
      answer: const ResponderAbsent(),
      server: _server(
        second: const SecondObfuscation(settings: _next, prepared: true),
      ),
    );

    await container.read(obfuscationArrivalProvider.future);

    expect(second(container), isNull);
  });

  test('a silent server changes nothing held', () async {
    final container = await start(
      answer: const ResponderSilent(),
      server: _server(
        second: const SecondObfuscation(settings: _next, prepared: true),
      ),
    );

    await container.read(obfuscationArrivalProvider.future);

    expect(second(container)?.settings, _next);
  });

  test('a key without the mark asks nothing', () async {
    final container = await start(
      answer: ResponderFound(preparedObfuscationDocument(_next)),
      server: _server(source: null),
    );

    await container.read(obfuscationArrivalProvider.future);

    expect(asked, isEmpty);
    expect(second(container), isNull);
  });
}
