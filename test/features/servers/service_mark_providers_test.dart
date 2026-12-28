import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/traffic/route_explainer.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/traffic/service_availability.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/route_check_providers.dart';
import 'package:verqis_client/features/servers/service_mark_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late List<String> asked;

  /// Set, a service answers after it, and a probed server before it stays silent.
  Completer<void>? held;
  AppFailure? routeFailure;

  Future<ProviderContainer> build() async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        routeExplainerProvider.overrideWithValue(
          RouteExplainer(
            channel,
            lookup: (_) async => switch (routeFailure) {
              final failure? => throw failure,
              null => const ['203.0.113.7'],
            },
          ),
        ),
        xrayProbeRunnerProvider.overrideWithValue((
          documents, {
          timeout,
          aroundTunnel = false,
          until,
        }) async {
          await held?.future;
          return const [ProbeSilence()];
        }),
        serviceAskerProvider.overrideWithValue((url) async {
          asked.add(url.host);
          await held?.future;
          return (status: 200, redirect: '', body: 'loc=FI\n');
        }),
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    asked = [];
    held = null;
    routeFailure = null;
    container = await build();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> raise() async {
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(decodeServer(id: 'a', json: amneziaServerJson()));
    await container
        .read(serversControllerProvider.notifier)
        .add(decodeServer(id: 'b', json: xrayIssuedServerJson()));
    await container.read(serversControllerProvider.notifier).activate('a');
    container.listen(connectionStateControllerProvider, (_, _) {});
    channel.emitStatus(
      ConnectionStatus.connected,
      session: const RunningSession(serverId: 'a'),
    );
    await pumpEventQueue();
  }

  Future<TunnelServiceCheck> check() async {
    await container.read(tunnelServiceCheckControllerProvider.notifier).run();
    return container.read(tunnelServiceCheckControllerProvider);
  }

  RouteExplanation answering(RouteDirection direction) => RouteExplanation(
    engine: RouteEngine.xray,
    verdicts: [
      RouteVerdict(direction: direction, reason: RouteReason.byDefault),
    ],
  );

  test('without a session nobody is asked', () async {
    expect((await check()).refusal, TunnelCheckRefusal.noSession);
    expect(asked, isEmpty);
  });

  test('an engine that cannot say the way leaves no mark', () async {
    await raise();
    channel.routeAnswer = null;

    expect((await check()).refusal, TunnelCheckRefusal.routeUnknown);
    expect(asked, isEmpty);
    expect(container.read(serviceMarksProvider), isEmpty);
  });

  test('a session that did not answer leaves the check free to run '
      'again', () async {
    await raise();
    channel.routeAnswer = answering(RouteDirection.tunnel);
    routeFailure = const TunnelFailure(TunnelFailureReason.serviceUnavailable);
    expect((await check()).refusal, TunnelCheckRefusal.routeUnknown);

    routeFailure = null;
    final again = await check();

    expect(again.running, isFalse);
    expect(again.refusal, isNull);
    expect(container.read(serviceMarksProvider).keys, ['a']);
  });

  test('a server chosen but not reached yet is not asked about', () async {
    await raise();
    channel.routeAnswer = answering(RouteDirection.tunnel);
    final probed = held = Completer<void>();
    await container.read(serversControllerProvider.notifier).activate('b');
    await pumpEventQueue();
    expect(container.read(activeServerProvider)?.id, 'b');

    final refused = container
        .read(tunnelServiceCheckControllerProvider.notifier)
        .run();
    probed.complete();
    await refused;
    await pumpEventQueue();

    expect(
      container.read(tunnelServiceCheckControllerProvider).refusal,
      TunnelCheckRefusal.sessionChanged,
    );
    expect(asked, isEmpty);
    expect(container.read(serviceMarksProvider), isEmpty);
  });

  test('answers across a session gone and back are nobody\'s', () async {
    await raise();
    channel.routeAnswer = answering(RouteDirection.tunnel);
    final answered = held = Completer<void>();
    final checking = check();
    await pumpEventQueue();
    expect(asked, isNotEmpty);

    for (final server in ['b', 'a']) {
      channel.emitStatus(
        ConnectionStatus.connected,
        session: RunningSession(serverId: server),
      );
      await pumpEventQueue();
    }
    answered.complete();

    expect((await checking).refusal, TunnelCheckRefusal.sessionChanged);
    expect(container.read(serviceMarksProvider), isEmpty);
  });

  test('the answers stay with the server after a restart', () async {
    await raise();
    channel.routeAnswer = answering(RouteDirection.tunnel);

    expect((await check()).refusal, isNull);
    container.dispose();
    container = await build();

    final mark = container.read(serviceMarksProvider)['a'];
    expect(mark?.reachOf(CheckedService.claude), ServiceReach.available);
  });
}
