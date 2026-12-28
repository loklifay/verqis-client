import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/exit_names_probe.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/exit_names_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// Past [namesSettleDelay], the first ask and the confirming one.
const Duration _confirmed = Duration(seconds: 10);

const Server _server = Server(
  id: 'a',
  name: 'Amsterdam',
  hostName: '203.0.113.10',
  containers: [],
);

const ExitNamesAnswer _stalls = (byName: false, byAddress: true);
const ExitNamesAnswer _answers = (byName: true, byAddress: true);
const ExitNamesAnswer _down = (byName: false, byAddress: false);

Map<String, Object?> _session({String protocol = 'xray'}) => <String, Object?>{
  ConfigKeys.protocol: protocol,
  ConfigKeys.sessionServerId: _server.id,
};

void main() {
  late FakeTunnelChannel channel;
  late int asked;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    asked = 0;
  });

  tearDown(() async => channel.dispose());

  Future<ProviderContainer> start({
    required List<ExitNamesAnswer?> answers,
    Map<String, Object?>? session,
    Server server = _server,
    bool names = true,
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
        nameProbeProvider.overrideWithValue(() async => names),
        exitNamesProbeProvider.overrideWithValue(
          () async => answers[asked++ % answers.length],
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(server);
    container
        .read(runningTunnelConfigProvider.notifier)
        .started(session ?? _session());
    container.listen(namesAtExitCheckProvider, (_, _) {});
    return container;
  }

  DateTime? flagOf(ProviderContainer container) => container
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId(_server.id)
      ?.namesOnDeviceUntil;

  testWidgets('two misses by name put the server under the flag for a day', (
    tester,
  ) async {
    final container = await start(answers: [_stalls]);

    await tester.pump(_confirmed);

    expect(asked, 2);
    final until = flagOf(container);
    expect(until, isNotNull);
    expect(
      until!.difference(DateTime.now()),
      greaterThan(namesOnDeviceFor - const Duration(minutes: 1)),
    );
  });

  testWidgets('one miss switches nothing', (tester) async {
    final container = await start(answers: [_stalls, _answers]);

    await tester.pump(_confirmed);

    expect(asked, 2);
    expect(flagOf(container), isNull);
  });

  testWidgets('a miss by address too is a network that is down', (
    tester,
  ) async {
    final container = await start(answers: [_down]);

    await tester.pump(_confirmed);

    expect(asked, 1);
    expect(flagOf(container), isNull);
  });

  testWidgets('a name that did not resolve is no finding', (tester) async {
    final container = await start(answers: [null]);

    await tester.pump(_confirmed);

    expect(flagOf(container), isNull);
  });

  testWidgets('names that do not resolve under the tunnel ask nothing', (
    tester,
  ) async {
    await start(answers: [_stalls], names: false);

    await tester.pump(const Duration(seconds: 30));

    expect(asked, 0);
  });

  testWidgets('a session of AmneziaWG asks nothing', (tester) async {
    await start(
      answers: [_stalls],
      session: _session(protocol: 'awg'),
    );

    await tester.pump(_confirmed);

    expect(asked, 0);
  });

  testWidgets('a server already under the flag asks nothing', (tester) async {
    await start(
      answers: [_stalls],
      server: _server.copyWith(
        namesOnDeviceUntil: DateTime.now().add(const Duration(hours: 1)),
      ),
    );

    await tester.pump(_confirmed);

    expect(asked, 0);
  });

  testWidgets('a server that hands .onion to its Tor asks nothing', (
    tester,
  ) async {
    await start(
      answers: [_stalls],
      server: _server.copyWith(
        containers: const [
          ContainerConfig(
            containerName: 'amnezia-xray',
            protocolConfig: XrayProtocolConfig(
              server: {},
              client: {},
              protocolName: 'xray',
            ),
            patches: {ServerPatchId.torOnion: {}},
          ),
        ],
      ),
    );

    await tester.pump(_confirmed);

    expect(asked, 0);
  });

  testWidgets('one whose flag ran out is asked again', (tester) async {
    final container = await start(
      answers: [_stalls],
      server: _server.copyWith(
        namesOnDeviceUntil: DateTime.now().subtract(const Duration(hours: 1)),
      ),
    );

    await tester.pump(_confirmed);

    expect(flagOf(container)!.isAfter(DateTime.now()), isTrue);
  });
}
