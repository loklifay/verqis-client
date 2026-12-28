import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/data/traffic/route_explainer.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/traffic/resolver_comparison.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/tunnel_exit_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/home/system_proxy_providers.dart';
import 'package:verqis_client/features/settings/network_check_providers.dart';
import 'package:verqis_client/features/settings/proxy_providers.dart';
import 'package:verqis_client/features/settings/route_check_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/dpi_engine_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/desktop/fake_service.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const RuleGroup _banks = RuleGroup(
  id: 'banks',
  name: 'Banks',
  source: RuleSource(
    url: 'https://lists.example/banks.txt',
    direction: RuleDirection.bypass,
    failure: RuleSourceFailure.unreachable,
  ),
);

final TrafficPolicy _policy = TrafficPolicy(
  rulesEnabled: true,
  groups: const [_banks],
  rules: [
    TrafficRule(
      kind: RuleKind.zone,
      value: 'bank.ru',
      direction: RuleDirection.bypass,
      groupId: _banks.id,
    ),
  ],
);

const Server _server = Server(
  id: 'home',
  name: 'Home',
  hostName: '203.0.113.7',
  containers: [],
);

void main() {
  late FakeTunnelChannel channel;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late ServiceClient client;
  late TunnelExit exit;
  late List<Server> askedAboutExit;
  late SystemProxyFinding proxy;
  late ProxyProfile profile;
  late Ipv6InEffect liveIpv6;
  late TrafficPolicy policy;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    client = ServiceClient(FakeService().connect);
    await client.statuses.firstWhere((status) => status == ServiceStatus.ready);
    exit = TunnelExit.throughServer;
    askedAboutExit = <Server>[];
    proxy = const NoSystemProxy();
    profile = ProxyProfile.disabled;
    liveIpv6 = _ipv6(Ipv6Mode.block);
    policy = _policy;
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, client: client).overrides,
        ...TestStores().overrides,
        serviceGeoTablesProvider.overrideWithValue(null),
        dpiEngineProvider.overrideWithValue(const UnsupportedDpiEngine()),
        activeTrafficPolicyProvider.overrideWithValue(_policy),
        effectiveTrafficPolicyProvider.overrideWith((ref) => policy),
        activeServerProvider.overrideWithValue(_server),
        activeProxyProfileProvider.overrideWith((ref) => profile),
        ipv6InEffectProvider.overrideWith((ref) => liveIpv6),
        nameProbeProvider.overrideWithValue(() async => true),
        systemProxySupportedProvider.overrideWithValue(true),
        systemProxyCheckProvider.overrideWithValue(() async => proxy),
        exitProbeProvider.overrideWithValue((server) async {
          askedAboutExit.add(server);
          return exit;
        }),
        routeExplainerProvider.overrideWith(
          (ref) =>
              RouteExplainer(channel, lookup: (name) async => ['198.51.100.7']),
        ),
      ],
    );
  });

  Future<void> open(WidgetTester tester, {bool connected = true}) async {
    // The binding checks pending timers before any [tearDown] runs.
    addTearDown(() async {
      container.dispose();
      await client.dispose();
      await channel.dispose();
      await tester.pump();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    if (connected) {
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pumpAndSettle();
      channel.emitStatistics(
        receivedBytes: 2048,
        sentBytes: 4096,
        lastHandshake: DateTime.now(),
      );
      // The session asks the server once on its own, not as part of the check.
      await tester.pump(const Duration(seconds: 3));
    }
    container.read(routerProvider).go(AppRoutes.networkCheck);
    await tester.pumpAndSettle();
  }

  Future<void> check(WidgetTester tester, {String name = ''}) async {
    await tester.enterText(find.byType(TextField), name);
    await tester.tap(find.text(l10n.networkCheckRun));
    await tester.pumpAndSettle();
  }

  AppButton copyButton(WidgetTester tester) => tester.widget<AppButton>(
    find.widgetWithText(AppButton, l10n.networkCheckCopy),
  );

  /// Takes the session down before its own delayed questions leave timers.
  Future<void> disconnect(WidgetTester tester) async {
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  testWidgets('with no tunnel up the lists are still read and nothing asked', (
    tester,
  ) async {
    await open(tester, connected: false);

    await check(tester);

    expect(find.text(l10n.networkCheckNoSession), findsNWidgets(4));

    expect(find.text(l10n.networkCheckRouteNotAsked), findsOneWidget);
    expect(find.text(l10n.networkCheckListsFresh(0, 1)), findsOneWidget);
    await tester.tap(find.text(l10n.networkCheckListsFresh(0, 1)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Banks'), findsOneWidget);
    expect(askedAboutExit, isEmpty);
    expect(copyButton(tester).onPressed, isNotNull);
  });

  testWidgets('a system proxy nothing listens on fails its step', (
    tester,
  ) async {
    proxy = const DeadSystemProxy((host: '127.0.0.1', port: 3067));
    await open(tester, connected: false);

    await check(tester);

    expect(find.text(l10n.networkCheckProxyDead), findsOneWidget);
    expect(
      container.read(networkCheckControllerProvider)?.text,
      contains('System proxy    nothing listens on its port'),
    );
  });

  testWidgets('a live session answers every step and the snapshot keeps it', (
    tester,
  ) async {
    channel.routeAnswer = const RouteExplanation(
      engine: RouteEngine.service,
      verdicts: [
        RouteVerdict(
          address: '198.51.100.7',
          direction: RouteDirection.bypass,
          reason: RouteReason.rule,
          ruleKind: RuleKind.zone,
          ruleValue: 'bank.ru',
        ),
      ],
    );
    await open(tester);

    await check(tester, name: 'online.bank.ru');

    expect(find.text(l10n.networkCheckServerAnswering), findsOneWidget);
    expect(find.text(l10n.networkCheckExitThrough), findsOneWidget);
    expect(find.text(l10n.networkCheckNamesResolve), findsOneWidget);
    expect(find.text(l10n.networkCheckWebRtcRules), findsOneWidget);
    expect(find.text(l10n.ruleDirectionBypass), findsOneWidget);

    expect(
      find.text(
        l10n.routeCheckRuleInGroup(l10n.ruleKindZone, 'bank.ru', 'Banks'),
      ),
      findsOneWidget,
    );
    expect(askedAboutExit, contains(_server));
    final kept = container.read(networkCheckControllerProvider);
    expect(kept?.text, contains('Exit            through the server'));
    expect(
      kept?.text,
      contains('Route           service: bypass by a zone rule'),
    );
    await disconnect(tester);
  });

  testWidgets('every press asks the server again', (tester) async {
    await open(tester);

    await check(tester);
    final asked = askedAboutExit.length;
    exit = TunnelExit.pastTunnel;
    await check(tester);

    expect(askedAboutExit, hasLength(asked + 1));
    expect(find.text(l10n.networkCheckExitPast), findsOneWidget);
    await disconnect(tester);
  });

  group('the proxy mode read off the session', () {
    testWidgets('a tunnel up under a proxy turned on is checked as one', (
      tester,
    ) async {
      profile = const ProxyProfile(
        mode: ProxyMode.loopback,
        user: 'user',
        password: 'secret',
      );
      await open(tester);

      await check(tester);

      expect(find.text(l10n.networkCheckExitThrough), findsOneWidget);
      expect(askedAboutExit, hasLength(2));
      await disconnect(tester);
    });

    testWidgets('a proxy session under a proxy turned off asks no exit', (
      tester,
    ) async {
      await open(tester, connected: false);
      channel.emitStatus(
        ConnectionStatus.connected,
        proxy: const ProxySession(listening: '127.0.0.1:1080'),
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      await check(tester);

      expect(askedAboutExit, isEmpty);
      expect(
        container.read(networkCheckControllerProvider)?.text,
        contains('Exit            not asked: proxy mode'),
      );
      await disconnect(tester);
    });
  });

  group('a session that asks AmneziaDNS', () {
    Future<void> openOnAmneziaDns(WidgetTester tester) async {
      await open(tester);
      container.read(runningTunnelConfigProvider.notifier).started({
        ConfigKeys.dns1: AmneziaDns.address,
      });
    }

    testWidgets('a SERVFAIL is its upstream failing, and names that still '
        'resolve are not credited to a second resolver', (tester) async {
      channel.resolverAnswer = true;
      channel.comparisonAnswer = const ResolverComparison(
        tunnel: ResolverSide(
          status: ResolverStatus.answered,
          resolver: AmneziaDns.address,
          rcode: 2,
        ),
        network: ResolverSide(status: ResolverStatus.none),
      );
      await openOnAmneziaDns(tester);

      await check(tester, name: 'online.bank.ru');

      expect(find.text(l10n.serviceAmneziaDns), findsOneWidget);
      expect(
        find.text(l10n.networkCheckAmneziaDnsUpstreamFailing),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.networkCheckAmneziaDnsUpstreamFailing));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(l10n.networkCheckAmneziaDnsSystemResolves),
        findsOneWidget,
      );
      expect(channel.comparisonQuestions, [
        ('example.com', AmneziaDns.address),
      ]);
      expect(
        container.read(networkCheckControllerProvider)?.text,
        allOf(
          contains('AmneziaDNS      SERVFAIL: its upstream fails'),
          contains('names still resolve through the system resolver'),
        ),
      );
      await disconnect(tester);
    });

    testWidgets('a resolver that keeps quiet is not asked about a name', (
      tester,
    ) async {
      channel.resolverAnswer = false;
      await openOnAmneziaDns(tester);

      await check(tester);

      expect(find.text(l10n.dnsAmneziaSilent), findsOneWidget);
      expect(channel.comparisonQuestions, isEmpty);
      await disconnect(tester);
    });
  });

  group('IPv6 in the WebRTC step', () {
    testWidgets('a session left past keeps its IPv6 past until it reconnects', (
      tester,
    ) async {
      liveIpv6 = _ipv6(Ipv6Mode.bypass, next: Ipv6Mode.block);
      await open(tester);
      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.block);

      await check(tester);

      expect(find.text(l10n.networkCheckWebRtcIpv6), findsOneWidget);
      await disconnect(tester);
    });

    testWidgets('a session that blocks it is not warned by the next choice', (
      tester,
    ) async {
      liveIpv6 = _ipv6(Ipv6Mode.block, next: Ipv6Mode.bypass);
      await open(tester);
      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.bypass);

      await check(tester);

      expect(find.text(l10n.networkCheckWebRtcIpv6), findsNothing);
      expect(find.text(l10n.networkCheckWebRtcRules), findsOneWidget);
      await disconnect(tester);
    });

    testWidgets('a session whose routes are not read is not called inside', (
      tester,
    ) async {
      liveIpv6 = _ipv6(Ipv6Mode.block, unread: true);
      policy = TrafficPolicy.empty;
      await open(tester);

      await check(tester);

      expect(find.text(l10n.networkCheckWebRtcIpv6Unknown), findsOneWidget);
      expect(find.text(l10n.networkCheckWebRtcInTunnel), findsNothing);
      await disconnect(tester);
    });
  });

  testWidgets('a session on another resolver has no AmneziaDNS step', (
    tester,
  ) async {
    await open(tester);

    await check(tester);

    expect(find.text(l10n.serviceAmneziaDns), findsNothing);
    expect(channel.resolverQuestions, isEmpty);
    await disconnect(tester);
  });

  testWidgets('an XRay server that passes only TCP fails the UDP step', (
    tester,
  ) async {
    channel.resolverAnswer = true;
    channel.datagramAnswer = false;
    await open(tester);
    container.read(runningTunnelConfigProvider.notifier).started({
      ConfigKeys.protocol: VpnProtocol.xray.wireName,
      ConfigKeys.dns1: '9.9.9.9',
      ConfigKeys.dns2: '',
    });

    await check(tester);

    expect(find.text(l10n.networkCheckStepUdp), findsOneWidget);
    expect(find.text(l10n.networkCheckUdpDropped), findsOneWidget);
    expect(channel.resolverQuestions, ['9.9.9.9']);
    expect(channel.datagramQuestions, ['9.9.9.9']);
    await disconnect(tester);
  });

  testWidgets('what is neither a name nor an address stops the check', (
    tester,
  ) async {
    await open(tester);

    await check(tester, name: 'not a name');

    expect(find.text(l10n.routeCheckInvalid), findsOneWidget);
    expect(container.read(networkCheckControllerProvider), isNull);
    expect(channel.routeQuestions, isEmpty);
    await disconnect(tester);
  });
}

Ipv6InEffect _ipv6(Ipv6Mode mode, {Ipv6Mode? next, bool unread = false}) =>
    (mode: mode, onXray: false, ownRoutes: false, next: next, unread: unread);
