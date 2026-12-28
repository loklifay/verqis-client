import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/live_answer.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/amnezia_dns_probe_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/live_reconfigure_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
  });

  tearDown(() async => channel.dispose());

  /// A key-only server, no session yet.
  Future<(ProviderContainer, Server)> pumped(WidgetTester tester) async {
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
      ],
    );
    final server = decodeServer(id: 'a', json: amneziaServerJson());
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(server);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pump();
    return (container, server);
  }

  /// A key-only server with a session up on it.
  Future<(ProviderContainer, Server)> connected(WidgetTester tester) async {
    final (container, server) = await pumped(tester);
    await container.read(connectionStateControllerProvider.notifier).connect();
    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    return (container, server);
  }

  testWidgets('without a session no config is built for the notice', (
    tester,
  ) async {
    final (container, _) = await pumped(tester);

    expect(container.read(activeTunnelConfigProvider.exists), isFalse);
    container.dispose();
  });

  testWidgets('a resolver the session found is what the notice names', (
    tester,
  ) async {
    final (container, server) = await connected(tester);

    final digest = container.read(
      runningTunnelConfigProvider,
    )![ConfigKeys.sessionConfigDigest]!;
    container.read(amneziaDnsFoundProvider.notifier).foundIn('$digest');
    await container
        .read(serversControllerProvider.notifier)
        .replace(withAmneziaDnsService(server));
    await tester.pump();
    await tester.pump();

    expect(find.text(l10n.dnsFoundOnServer), findsOneWidget);
    expect(find.text(l10n.commonAppliesAfterReconnect), findsNothing);
    container.dispose();
  });

  testWidgets('a config the session takes asks for no reconnect', (
    tester,
  ) async {
    final (container, server) = await connected(tester);
    channel.reconfigureAnswer = true;

    await container
        .read(serversControllerProvider.notifier)
        .replace(withAmneziaDnsService(server));
    await tester.pump();

    expect(channel.reconfiguredWith, hasLength(1));
    expect(find.text(l10n.commonAppliesAfterReconnect), findsNothing);
    expect(find.text(l10n.commonRulesKeepOpenFlows), findsNothing);
    expect(container.read(tunnelConfigDriftProvider), isFalse);
    expect(
      container.read(runningTunnelConfigProvider),
      channel.reconfiguredWith.single,
    );
    container.dispose();
  });

  testWidgets('any other change is named as before', (tester) async {
    final (container, server) = await connected(tester);

    await container
        .read(serversControllerProvider.notifier)
        .replace(withAmneziaDnsService(server));
    await tester.pump();
    await tester.pump();

    expect(find.text(l10n.commonAppliesAfterReconnect), findsOneWidget);
    container.dispose();
  });

  testWidgets('an edit made while connecting is handed over once up', (
    tester,
  ) async {
    final (container, server) = await pumped(tester);
    channel.reconfigureAnswer = true;
    await container.read(connectionStateControllerProvider.notifier).connect();

    await container
        .read(serversControllerProvider.notifier)
        .replace(withAmneziaDnsService(server));
    await tester.pump();
    expect(channel.reconfiguredWith, isEmpty);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();

    expect(channel.reconfiguredWith, hasLength(1));
    expect(container.read(tunnelConfigDriftProvider), isFalse);
    container.dispose();
  });

  testWidgets('an edit after a refused one is handed over too', (tester) async {
    final (container, server) = await connected(tester);
    final edited = withAmneziaDnsService(server);
    await container.read(serversControllerProvider.notifier).replace(edited);
    await tester.pump();

    await container
        .read(serversControllerProvider.notifier)
        .replace(edited.copyWith(dns2: '9.9.9.9'));
    await tester.pump();

    expect(channel.reconfiguredWith, hasLength(2));
    expect(
      container.read(liveReconfigureProvider)?.digest,
      container.read(unsentConfigDigestProvider),
    );
    container.dispose();
  });

  testWidgets('a refused change says what it waits for', (tester) async {
    final (container, server) = await connected(tester);
    channel.reconfigureWaitsFor = LiveWait.localNetwork;

    await container
        .read(serversControllerProvider.notifier)
        .replace(withAmneziaDnsService(server));
    await tester.pump();
    await tester.pump();

    expect(find.text(l10n.commonAppliesAfterReconnect), findsOneWidget);
    expect(find.text(l10n.liveWaitLocalNetwork), findsOneWidget);
    container.dispose();
  });

  testWidgets('a rule taken by raising the way out anew says nothing more', (
    tester,
  ) async {
    final (container, _) = await connected(tester);
    channel
      ..reconfigureAnswer = true
      ..reconfigureDropsFlows = true;
    final policy = container.read(trafficPolicyControllerProvider.notifier);

    await policy.addRule(
      const TrafficRule(
        kind: RuleKind.domain,
        value: 'example.com',
        direction: RuleDirection.bypass,
      ),
    );
    await policy.setRulesEnabled(enabled: true);
    await tester.pump();
    await tester.pump();

    expect(channel.reconfiguredWith, hasLength(1));
    expect(find.text(l10n.commonRulesKeepOpenFlows), findsNothing);
    expect(find.text(l10n.commonAppliesAfterReconnect), findsNothing);
    container.dispose();
  });

  testWidgets('a rule the session takes says open flows keep their way', (
    tester,
  ) async {
    final (container, _) = await connected(tester);
    channel.reconfigureAnswer = true;
    final policy = container.read(trafficPolicyControllerProvider.notifier);

    await policy.addRule(
      const TrafficRule(
        kind: RuleKind.domain,
        value: 'example.com',
        direction: RuleDirection.bypass,
      ),
    );
    await policy.setRulesEnabled(enabled: true);
    await tester.pump();
    await tester.pump();

    expect(channel.reconfiguredWith, hasLength(1));
    expect(find.text(l10n.commonRulesKeepOpenFlows), findsOneWidget);
    expect(find.text(l10n.commonAppliesAfterReconnect), findsNothing);
    container.dispose();
  });

  testWidgets('a screen of one edit after another says open flows once', (
    tester,
  ) async {
    final (container, _) = await connected(tester);
    channel.reconfigureAnswer = true;
    final policy = container.read(trafficPolicyControllerProvider.notifier);
    Future<void> addRule(String name) async {
      await policy.addRule(
        TrafficRule(
          kind: RuleKind.domain,
          value: name,
          direction: RuleDirection.bypass,
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    final screen = container.listen(sessionNoticesSaidProvider, (_, _) {});
    await policy.setRulesEnabled(enabled: true);
    await addRule('example.com');
    expect(find.text(l10n.commonRulesKeepOpenFlows), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));

    await addRule('example.org');
    expect(channel.reconfiguredWith, hasLength(2));
    expect(find.text(l10n.commonRulesKeepOpenFlows), findsNothing);

    screen.close();
    await tester.pump();
    await addRule('example.net');
    expect(find.text(l10n.commonRulesKeepOpenFlows), findsOneWidget);
    container.dispose();
  });
}
