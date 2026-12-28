import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/home/amnezia_dns_probe_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// Past [namesSettleDelay] and the question.
const Duration _answered = Duration(seconds: 3);

/// Past [namesRetryDelays] as well: names fail only once every ask has.
const Duration _namesFailed = Duration(seconds: 18);

/// Added by key: nothing scans it.
const Server _server = Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [],
);

Map<String, Object?> _session({bool seeking = true}) => <String, Object?>{
  ConfigKeys.sessionServerId: _server.id,
  ConfigKeys.sessionConfigDigest: 'digest',
  if (seeking) ConfigKeys.probedResolvers: <Object?>[AmneziaDns.address],
};

void main() {
  late FakeTunnelChannel channel;
  late List<String> asked;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    asked = [];
  });

  tearDown(() async => channel.dispose());

  Future<ProviderContainer> start({
    required bool? answer,
    required Map<String, Object?> session,
    List<bool?>? answers,
    Server server = _server,
    bool? names,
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
        ...TestStores().overrides,
        sessionSettledProvider.overrideWithValue(true),
        resolverProbeProvider.overrideWithValue((address) async {
          asked.add(address);
          return answers == null ? answer : answers[asked.length - 1];
        }),
        if (names != null)
          nameProbeProvider.overrideWithValue(() async => names),
      ],
    );
    addTearDown(container.dispose);
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(server);
    container.read(runningTunnelConfigProvider.notifier).started(session);
    container.listen(amneziaDnsProbeProvider, (_, _) {});
    container.listen(namesCheckProvider, (_, _) {});
    return container;
  }

  Server? stored(ProviderContainer container) =>
      container.read(serversControllerProvider).value?.servers.withId('a');

  testWidgets('a resolver that answers is recorded on its server', (
    tester,
  ) async {
    final container = await start(answer: true, session: _session());

    await tester.pump(_answered);

    expect(asked, [AmneziaDns.address]);
    expect(hasAmneziaDns(stored(container)), isTrue);
    expect(container.read(amneziaDnsFoundProvider), 'digest');
  });

  testWidgets('a silent one leaves the server as it was', (tester) async {
    final container = await start(answer: false, session: _session());

    await tester.pump(_namesFailed);

    // Seeking meets silence wherever none runs, so it is not asked again.
    expect(asked, [AmneziaDns.address]);

    expect(hasAmneziaDns(stored(container)), isFalse);
    expect(container.read(amneziaDnsFoundProvider), isNull);
  });

  testWidgets('an engine that cannot ask is no answer', (tester) async {
    final container = await start(answer: null, session: _session());

    await tester.pump(_answered);

    expect(hasAmneziaDns(stored(container)), isFalse);
  });

  testWidgets('a session that seeks nothing asks nothing', (tester) async {
    await start(answer: true, session: _session(seeking: false));

    await tester.pump(_answered);

    expect(asked, isEmpty);
  });

  testWidgets('the resolver a session uses is asked whether it still answers', (
    tester,
  ) async {
    final container = await start(
      answer: false,
      session: _session(seeking: false),
      server: withAmneziaDnsService(_server),
    );

    await tester.pump(_namesFailed);

    expect(asked, List.filled(namesRetryDelays.length + 1, AmneziaDns.address));
    expect(
      container.read(amneziaDnsProbeProvider).value,
      AmneziaDnsAnswer.silent,
    );
    // A blink of the network would otherwise wipe what was found.
    expect(hasAmneziaDns(stored(container)), isTrue);
  });

  testWidgets('one that answers is nothing to say', (tester) async {
    final container = await start(
      answer: true,
      session: _session(seeking: false),
      server: withAmneziaDnsService(_server),
    );

    await tester.pump(_answered);

    expect(asked, [AmneziaDns.address]);
    expect(container.read(amneziaDnsProbeProvider).value, isNull);
  });

  testWidgets('one that answers on a later ask is nothing to say', (
    tester,
  ) async {
    final container = await start(
      answer: false,
      answers: [false, true],
      session: _session(seeking: false),
      server: withAmneziaDnsService(_server),
    );

    await tester.pump(_namesFailed);

    expect(asked, [AmneziaDns.address, AmneziaDns.address]);
    expect(container.read(amneziaDnsProbeProvider).value, isNull);
  });

  testWidgets('silence an engine cannot hear is not reported', (tester) async {
    final container = await start(
      answer: null,
      session: _session(seeking: false),
      server: withAmneziaDnsService(_server),
    );

    await tester.pump(_answered);

    expect(container.read(amneziaDnsProbeProvider).value, isNull);
  });

  testWidgets('a server with SSH is left to its scan', (tester) async {
    await start(
      answer: false,
      session: _session(seeking: false),
      server: withAmneziaDnsService(
        _server.copyWith(
          credentials: const ServerCredentials(
            userName: 'root',
            secretData: 'secret',
          ),
        ),
      ),
    );

    await tester.pump(_answered);

    expect(asked, isEmpty);
  });

  testWidgets('a silent AmneziaDNS speaks for the names that fail', (
    tester,
  ) async {
    final container = await start(
      answer: false,
      session: _session(seeking: false),
      server: withAmneziaDnsService(_server),
      names: false,
    );

    await tester.pump(_namesFailed);

    expect(
      container.read(namesCheckProvider).value,
      NamesCheck.amneziaDnsSilent,
    );
  });

  testWidgets('failing names are said as they are elsewhere', (tester) async {
    final container = await start(
      answer: false,
      session: _session(seeking: false),
      names: false,
    );

    await tester.pump(_namesFailed);

    expect(container.read(namesCheckProvider).value, NamesCheck.failing);
  });
}
