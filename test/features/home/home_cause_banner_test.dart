import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/system_proxy_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// What a machine with WARP routing most of the public space reported.
const List<ForeignTunnel> _warp = [
  ForeignTunnel(
    name: 'CloudflareWARP',
    description: 'Cloudflare WARP Interface Tunnel',
  ),
];

const String _notice =
    'Traffic is intercepted by Cloudflare WARP Interface Tunnel';

void main() {
  late FakeTunnelChannel channel;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
  });

  tearDown(() async => channel.dispose());

  /// Built in the test body: a container made outside it hangs a widget test.
  Future<ProviderContainer> start(
    WidgetTester tester, {
    SystemProxyFinding proxy = const NoSystemProxy(),
  }) async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        systemProxyCheckProvider.overrideWithValue(() async => proxy),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pump();
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: 'a',
            json: twoContainerServerJson(name: 'Berlin'),
          ),
        );
    await tester.pump();
    return container;
  }

  testWidgets('the tunnel that takes the traffic is named while connecting', (
    tester,
  ) async {
    final container = await start(tester);
    channel.emitStatus(ConnectionStatus.connecting, foreignTunnels: _warp);
    await tester.pump();
    await tester.pump();

    expect(find.text(_notice), findsOneWidget);
    container.dispose();
  });

  testWidgets('an idle button says nothing about another VPN', (tester) async {
    final container = await start(tester);
    channel.emitStatus(ConnectionStatus.disconnected, foreignTunnels: _warp);
    await tester.pump();
    await tester.pump();

    expect(find.text(_notice), findsNothing);
    container.dispose();
  });

  testWidgets('a failure keeps the name beside its reason', (tester) async {
    final container = await start(tester);
    channel.emitStatus(ConnectionStatus.connecting, foreignTunnels: _warp);
    await tester.pump();
    channel.emitFailure(
      const TunnelFailure(TunnelFailureReason.handshakeTimeout),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('No answer from the server'), findsWidgets);
    expect(find.text(_notice), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    container.dispose();
  });

  testWidgets('filters that did not go in stand over an idle button', (
    tester,
  ) async {
    final container = await start(tester);
    channel.emitStatus(
      ConnectionStatus.disconnected,
      killSwitch: KillSwitchState.failed,
    );
    await tester.pump();
    await tester.pump();

    expect(
      find.text('The kill switch is on and its filters did not go in'),
      findsOneWidget,
    );
    container.dispose();
  });

  testWidgets('filters Windows switched off stand over an idle button', (
    tester,
  ) async {
    final container = await start(tester);
    channel.emitStatus(
      ConnectionStatus.disconnected,
      killSwitch: KillSwitchState.switchedOff,
    );
    await tester.pump();
    await tester.pump();

    expect(
      find.text(
        'The kill switch filters are in place and Windows switched them off',
      ),
      findsOneWidget,
    );
    container.dispose();
  });

  group('the system proxy', () {
    const dead = 'The system proxy does not answer';
    const inUse = 'A system proxy is on';

    testWidgets('one nothing listens on is named over an idle button', (
      tester,
    ) async {
      final container = await start(
        tester,
        proxy: const DeadSystemProxy((host: '127.0.0.1', port: 3067)),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text(dead), findsOneWidget);
      expect(find.textContaining('127.0.0.1:3067'), findsOneWidget);
      container.dispose();
    });

    testWidgets('one that works is named only while connecting', (
      tester,
    ) async {
      final container = await start(
        tester,
        proxy: const SystemProxyInUse(
          SystemProxySetting(servers: [(host: '127.0.0.1', port: 3067)]),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text(inUse), findsNothing);

      channel.emitStatus(ConnectionStatus.connecting);
      await tester.pump();
      await tester.pump();

      expect(find.text(inUse), findsOneWidget);
      container.dispose();
    });
  });
}
