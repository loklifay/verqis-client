import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/server/local_session.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late String rowTitle;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    rowTitle = l10n.commonAlphaOf(l10n.localSessionName);
  });

  Future<void> build({required bool engine, bool bypass = true}) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store).overrides,
        localSessionEngineProvider.overrideWithValue(engine),
        onDesktopHostProvider.overrideWithValue(false),
      ],
    );
    if (bypass) {
      await container
          .read(dpiBypassEnabledControllerProvider.notifier)
          .set(enabled: true);
    }
  }

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> openServers(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.servers);
    await tester.pumpAndSettle();
  }

  Future<void> seedServer() => container
      .read(serversControllerProvider.notifier)
      .add(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'First'),
        ),
      );

  testWidgets('the row is offered under the servers of the installation', (
    tester,
  ) async {
    await build(engine: true);
    await openServers(tester);
    await seedServer();
    await tester.pumpAndSettle();

    expect(find.text(rowTitle), findsOneWidget);
  });

  testWidgets('a device with no engine for it is not offered the row', (
    tester,
  ) async {
    await build(engine: false);
    await openServers(tester);

    expect(find.text(rowTitle), findsNothing);
  });

  testWidgets('nor is a device whose bypass is switched off', (tester) async {
    await build(engine: true, bypass: false);
    await openServers(tester);

    expect(find.text(rowTitle), findsNothing);
  });

  testWidgets('choosing it makes it active without storing a server', (
    tester,
  ) async {
    await build(engine: true);
    await openServers(tester);
    await seedServer();
    await tester.pumpAndSettle();

    await tester.tap(find.text(rowTitle));
    await tester.pumpAndSettle();

    expect(container.read(activeServerProvider)?.id, localSessionId);
    expect(
      container.read(serversControllerProvider).value?.servers.length,
      1,
      reason: 'the list of servers is what was installed, and nothing else',
    );
  });

  testWidgets('rules into the tunnel are shown before it is chosen', (
    tester,
  ) async {
    await build(engine: true);
    await openServers(tester);
    await seedServer();
    final rules = container.read(trafficPolicyControllerProvider.notifier);
    await rules.setRulesEnabled(enabled: true);
    TrafficRule rule(String value, {bool enabled = true}) => TrafficRule(
      kind: RuleKind.zone,
      value: value,
      direction: RuleDirection.tunnel,
      enabled: enabled,
    );
    await rules.addRule(rule('one.example'));
    await rules.addRule(rule('two.example'));
    await rules.addRule(rule('off.example', enabled: false));
    await tester.pumpAndSettle();

    await tester.tap(find.text(rowTitle));
    await tester.pumpAndSettle();

    expect(container.read(activeServerProvider)?.id, 'a');
    expect(find.text(l10n.localSessionConflictsTitle(2)), findsOneWidget);
    expect(find.text('one.example'), findsOneWidget);
    expect(find.text('two.example'), findsOneWidget);
    expect(find.text('off.example'), findsNothing);

    await tester.tap(find.text(l10n.localSessionConflictsOpen));
    await tester.pumpAndSettle();
    expect(find.text(l10n.screenSiteSplit), findsWidgets);

    await rules.removeRules({rule('one.example'), rule('two.example')});
    container.read(routerProvider).go(AppRoutes.servers);
    await tester.pumpAndSettle();
    await tester.tap(find.text(rowTitle));
    await tester.pumpAndSettle();
    expect(container.read(activeServerProvider)?.id, localSessionId);
  });

  /// Checks the menu, not the press: without one the long press reaches the row.
  testWidgets('it carries no menu of its own', (tester) async {
    await build(engine: true);
    await openServers(tester);

    await tester.longPress(find.text(rowTitle));
    await tester.pumpAndSettle();

    expect(find.text(l10n.serverMenuRename), findsNothing);
    expect(find.text(l10n.serverMenuDelete), findsNothing);
  });

  testWidgets('the row in use opens the bypass screen', (tester) async {
    await build(engine: true);
    await openServers(tester);

    await tester.tap(find.text(rowTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text(rowTitle));
    await tester.pumpAndSettle();

    expect(find.text(l10n.commonAlphaOf(l10n.screenDpiBypass)), findsOneWidget);
  });
}
