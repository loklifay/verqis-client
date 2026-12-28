import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/traffic/name_probe.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/features/home/amnezia_dns_probe_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/tunnel_exit_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// Past [namesSettleDelay] and the query, and short of the life of the toast.
const Duration _answered = Duration(seconds: 3);

/// Past [namesRetryDelays] as well: names fail only once every ask has.
const Duration _namesFailed = Duration(seconds: 18);

const Server _server = Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [],
  credentials: ServerCredentials(userName: 'root', secretData: 'secret'),
);

/// Added by a key that named the resolver, which nothing scans.
final Server _keyed = withAmneziaDnsService(
  const Server(
    id: 'b',
    name: 'Paris',
    hostName: '203.0.113.20',
    containers: [],
    dns1: AmneziaDns.address,
  ),
);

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
    required bool resolving,
    NameProbe? nameProbe,
    TunnelExit exit = TunnelExit.throughServer,
    bool? amneziaDnsAnswers,
    bool fromSource = false,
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
        nameProbeProvider.overrideWithValue(nameProbe ?? () async => resolving),
        exitProbeProvider.overrideWithValue((server) async => exit),
        if (amneziaDnsAnswers != null)
          resolverProbeProvider.overrideWithValue(
            (address) async => amneziaDnsAnswers,
          ),
      ],
    );
    await container.read(serversControllerProvider.future);
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(_server);
    if (amneziaDnsAnswers != null) {
      if (fromSource) {
        await servers.settleSubscription(
          const ServerGroup(
            id: 'sub',
            name: 'Provider',
            source: SubscriptionSource(url: 'https://panel.example/s'),
          ),
          [_keyed],
        );
      } else {
        await servers.add(_keyed);
      }
      container.read(runningTunnelConfigProvider.notifier).started({
        ConfigKeys.sessionServerId: _keyed.id,
        ConfigKeys.sessionConfigDigest: 'digest',
      });
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pump();
    return container;
  }

  testWidgets('a tunnel that resolves nothing says so', (tester) async {
    final container = await start(tester, resolving: false);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_namesFailed);
    await tester.pump();

    expect(
      find.text('The tunnel is up, but names do not resolve'),
      findsOneWidget,
    );
    expect(find.text('DNS settings'), findsOneWidget);
    // The session keeps a timer of its own, and the tree is torn down first.
    container.dispose();
  });

  /// The notice stands above the router, where a context finds no navigator.
  testWidgets('the action opens the DNS screen', (tester) async {
    final container = await start(tester, resolving: false);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_namesFailed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('DNS settings'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(
      container.read(routerProvider).state.uri.toString(),
      SettingLink.dnsInUse.location,
    );
    container.dispose();
  });

  testWidgets('a tunnel that resolves says nothing', (tester) async {
    final container = await start(tester, resolving: true);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_answered);
    await tester.pump();

    expect(
      find.text('The tunnel is up, but names do not resolve'),
      findsNothing,
    );
    container.dispose();
  });

  testWidgets('names that answer on a later ask say nothing', (tester) async {
    var asked = 0;
    final container = await start(
      tester,
      resolving: false,
      nameProbe: () async => ++asked > 1,
    );

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_namesFailed);
    await tester.pump();

    expect(asked, 2);
    expect(container.read(namesResolveUnderTunnelProvider).value, isTrue);
    expect(
      find.text('The tunnel is up, but names do not resolve'),
      findsNothing,
    );
    container.dispose();
  });

  testWidgets('nothing is asked while no tunnel is up', (tester) async {
    final container = await start(tester, resolving: false);

    await tester.pump(_answered);
    await tester.pump();

    expect(container.read(namesResolveUnderTunnelProvider).value, isNull);
    expect(
      find.text('The tunnel is up, but names do not resolve'),
      findsNothing,
    );
    container.dispose();
  });

  testWidgets('nothing is asked until the session has settled', (tester) async {
    final container = await start(
      tester,
      resolving: false,
      exit: TunnelExit.pastTunnel,
    );

    channel.emitStatus(ConnectionStatus.connected, settling: true);
    await tester.pump();
    await tester.pump(_answered);
    await tester.pump();

    expect(container.read(namesResolveUnderTunnelProvider).value, isNull);
    expect(container.read(tunnelExitProvider).value, isNull);
    expect(
      find.text('The tunnel is up, but names do not resolve'),
      findsNothing,
    );

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_namesFailed);
    await tester.pump();

    expect(container.read(namesResolveUnderTunnelProvider).value, isFalse);
    expect(container.read(tunnelExitProvider).value, TunnelExit.pastTunnel);
    container.dispose();
  });

  testWidgets('an exit past the tunnel says so', (tester) async {
    final container = await start(
      tester,
      resolving: true,
      exit: TunnelExit.pastTunnel,
    );

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_answered);
    await tester.pump();

    expect(
      find.text("The server sees this app's traffic past the tunnel"),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Details'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(
      container.read(routerProvider).state.uri.toString(),
      SettingLink.splitTunneling.location,
    );
    container.dispose();
  });

  testWidgets('an exit through the server says nothing', (tester) async {
    final container = await start(tester, resolving: true);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_answered);
    await tester.pump();

    expect(
      find.text("The server sees this app's traffic past the tunnel"),
      findsNothing,
    );
    container.dispose();
  });

  testWidgets('a silent AmneziaDNS is said instead of the names', (
    tester,
  ) async {
    final container = await start(
      tester,
      resolving: false,
      amneziaDnsAnswers: false,
    );

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_namesFailed);
    await tester.pump();

    expect(
      find.text('AmneziaDNS on the server does not answer'),
      findsOneWidget,
    );
    expect(find.text('Stop using it'), findsOneWidget);
    expect(
      find.text('The tunnel is up, but names do not resolve'),
      findsNothing,
    );
    container.dispose();
  });

  testWidgets('the action stops using it on the server', (tester) async {
    final container = await start(
      tester,
      resolving: false,
      amneziaDnsAnswers: false,
    );

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_namesFailed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Stop using it'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final stored = container
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(_keyed.id);
    expect(hasAmneziaDns(stored), isFalse);
    expect(stored?.dns1, isNull);
    container.dispose();
  });

  testWidgets("a source's server is warned without the action", (tester) async {
    final container = await start(
      tester,
      resolving: false,
      amneziaDnsAnswers: false,
      fromSource: true,
    );

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_namesFailed);
    await tester.pump();

    expect(
      find.text('AmneziaDNS on the server does not answer'),
      findsOneWidget,
    );
    expect(find.text('Stop using it'), findsNothing);
    container.dispose();
  });

  testWidgets('an AmneziaDNS that answers leaves the names to say', (
    tester,
  ) async {
    final container = await start(
      tester,
      resolving: false,
      amneziaDnsAnswers: true,
    );

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(_namesFailed);
    await tester.pump();

    expect(find.text('AmneziaDNS on the server does not answer'), findsNothing);
    expect(
      find.text('The tunnel is up, but names do not resolve'),
      findsOneWidget,
    );
    container.dispose();
  });
}
