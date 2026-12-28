import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
  });

  tearDown(() async => channel.dispose());

  Future<ProviderContainer> start(
    WidgetTester tester, {
    TestStores? stores,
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
        ...(stores ?? TestStores()).overrides,
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pump();
    return container;
  }

  testWidgets('a refused proxy port leads to the proxy screen', (tester) async {
    final container = await start(tester);

    channel.emitFailure(
      const TunnelFailure(TunnelFailureReason.proxyPortUnavailable),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Proxy'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(
      container.read(routerProvider).state.uri.toString(),
      SettingLink.proxy.location,
    );
    container.dispose();
  });

  testWidgets('a server refused over unreadable rule sets can go without '
      'them', (tester) async {
    final servers = InMemorySecureStore(
      entries: {
        StorageKeys.serversList: [
          amneziaServerJson(name: 'Home')..[storedServerIdKey] = 'home',
        ],
        StorageKeys.ruleSetsOn: [const ServerRuleSet('home').key],
      },
    );
    final container = await start(tester, stores: TestStores(servers: servers));
    await tester.runAsync(
      () => container.read(serversControllerProvider.future),
    );

    channel.emitFailure(
      const ConfigFailure(
        ConfigFailureReason.providerRulesUnreadable,
        detail: 'home',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Turn off rules'));
    await tester.runAsync(() => pumpEventQueue());
    await tester.pump();

    final stored = await tester.runAsync(() => servers.load());
    expect(switch (stored) {
      Success(:final value) => value[StorageKeys.ruleSetsOn],
      _ => fail('the servers did not load'),
    }, isEmpty);
    container.dispose();
  });

  testWidgets('a failure of the server offers no way to the proxy', (
    tester,
  ) async {
    final container = await start(tester);

    channel.emitFailure(const TunnelFailure(TunnelFailureReason.startFailed));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Proxy'), findsNothing);
    container.dispose();
  });
}
