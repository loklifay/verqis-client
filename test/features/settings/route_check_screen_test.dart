import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/data/traffic/route_explainer.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/resolver_comparison.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/route_check_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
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

const RuleGroup _banks = RuleGroup(id: 'banks', name: 'Banks');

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
    TrafficRule(
      kind: RuleKind.zone,
      value: 'bank.ru',
      direction: RuleDirection.block,
      flow: FlowCondition.of(
        network: RuleNetwork.udp,
        ports: const [PortRange.single(443)],
      ),
    ),
  ],
);

const Server _server = Server(
  id: 'home',
  name: 'Home',
  hostName: '203.0.113.7',
  containers: [],
  dns1: '9.9.9.9',
);

void main() {
  late FakeTunnelChannel channel;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late ServiceClient client;
  late List<String> looked;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    client = ServiceClient(FakeService().connect);
    await client.statuses.firstWhere((status) => status == ServiceStatus.ready);
    looked = <String>[];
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
        effectiveTrafficPolicyProvider.overrideWithValue(_policy),
        activeServerProvider.overrideWithValue(_server),
        activeProtocolProvider.overrideWithValue(VpnProtocol.awg),
        onDesktopHostProvider.overrideWithValue(false),
        installedAppsProvider.overrideWith(
          (ref) async => const [
            InstalledApp(
              packageName: 'com.example.game',
              name: 'Puzzle Game',
              hasIcon: false,
              isLaunchable: true,
              isSystem: false,
            ),
          ],
        ),
        routeExplainerProvider.overrideWith(
          (ref) => RouteExplainer(
            channel,
            lookup: (name) async {
              looked.add(name);
              return ['198.51.100.7'];
            },
          ),
        ),
      ],
    );
  });

  Future<void> open(
    WidgetTester tester, {
    bool connected = true,
    String location = AppRoutes.routeCheck,
  }) async {
    // The binding checks pending timers before any [tearDown] runs.
    addTearDown(() async {
      container.dispose();
      await client.dispose();
      await channel.dispose();
      await tester.pump();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    if (connected) channel.emitStatus(ConnectionStatus.connected);
    container.read(routerProvider).go(location);
    await tester.pumpAndSettle();
  }

  AppButton askButton(WidgetTester tester) => tester.widget<AppButton>(
    find.widgetWithText(AppButton, l10n.routeCheckAsk),
  );

  /// A live session's clock would outlive the test.
  Future<void> disconnect(WidgetTester tester) async {
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  }

  Future<void> ask(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.text(l10n.routeCheckAsk));
    await tester.pumpAndSettle();
  }

  testWidgets('with no tunnel up nothing is asked and the screen says why', (
    tester,
  ) async {
    await open(tester, connected: false);

    expect(find.text(l10n.routeCheckNoSession), findsOneWidget);
    expect(askButton(tester).onPressed, isNull);
  });

  testWidgets('a site another screen names is asked at once', (tester) async {
    await open(tester, location: '${AppRoutes.routeCheck}?target=bank.ru');

    expect(looked, ['bank.ru']);
    expect(find.widgetWithText(TextField, 'bank.ru'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('a site named with no tunnel up waits in the field', (
    tester,
  ) async {
    await open(
      tester,
      connected: false,
      location: '${AppRoutes.routeCheck}?target=bank.ru',
    );

    expect(looked, isEmpty);
    expect(find.widgetWithText(TextField, 'bank.ru'), findsOneWidget);
  });

  testWidgets('the answer names the rule, its category and the resolver', (
    tester,
  ) async {
    channel.routeAnswer = const RouteExplanation(
      engine: RouteEngine.service,
      resolver: ResolverRoute.network,
      resolverAddress: '192.168.0.1',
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

    await ask(tester, 'https://online.bank.ru/login');

    expect(looked, ['online.bank.ru']);
    expect(channel.routeQuestions.single.addresses, ['198.51.100.7']);
    expect(find.text(l10n.routeCheckEngineService), findsOneWidget);
    expect(find.text('192.168.0.1'), findsOneWidget);
    expect(find.text(l10n.routeCheckResolverNetworkDetail), findsOneWidget);
    expect(find.text(l10n.ruleDirectionBypass), findsOneWidget);
    expect(
      find.text(
        l10n.routeCheckRuleInGroup(l10n.ruleKindZone, 'bank.ru', 'Banks'),
      ),
      findsOneWidget,
    );
    expect(find.text('198.51.100.7'), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('a rule for some flows alone is named as not counted while it '
      'acts', (tester) async {
    channel.routeAnswer = const RouteExplanation(
      engine: RouteEngine.classifier,
      verdicts: [
        RouteVerdict(
          address: '198.51.100.7',
          direction: RouteDirection.tunnel,
          reason: RouteReason.byDefault,
        ),
      ],
    );
    final note = find.text(
      l10n.routeCheckFlowRules('bank.ru · QUIC · ${l10n.ruleDirectionBlock}'),
    );
    await open(tester);

    await ask(tester, 'online.bank.ru');
    expect(note, findsNothing);

    await container
        .read(ruleFlowConditionsControllerProvider.notifier)
        .set(enabled: true);
    await tester.pumpAndSettle();
    expect(note, findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('an including list of programs says whom the answer is for', (
    tester,
  ) async {
    channel.routeAnswer = const RouteExplanation(
      engine: RouteEngine.service,
      chosenInTunnel: true,
      verdicts: [
        RouteVerdict(
          address: '198.51.100.7',
          direction: RouteDirection.bypass,
          reason: RouteReason.byDefault,
        ),
      ],
    );
    await open(tester);

    await ask(tester, '198.51.100.7');

    expect(find.text(l10n.routeCheckChosenOthers), findsOneWidget);
    expect(find.text(l10n.routeCheckChosenCore), findsNothing);
    await disconnect(tester);
  });

  testWidgets('an app off the network is said first, and the address is moot', (
    tester,
  ) async {
    channel.routeAnswer = const RouteExplanation(
      engine: RouteEngine.classifier,
      app: AppRoute(
        AppRouteVerdict.blocked,
        reason: AppBlockReason.network,
        network: AppBlockNetwork.cellular,
      ),
      verdicts: [
        RouteVerdict(
          address: '198.51.100.7',
          direction: RouteDirection.bypass,
          reason: RouteReason.byDefault,
        ),
      ],
    );
    await open(tester);

    await tester.tap(find.text(l10n.routeCheckApp));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Puzzle Game'));
    await tester.pumpAndSettle();
    await ask(tester, '198.51.100.7');

    expect(channel.routeQuestions.single.app, 'com.example.game');
    expect(find.text(l10n.routeCheckAppBlockedCellular), findsOneWidget);
    expect(find.text(l10n.ruleDirectionBypass), findsNothing);
    await disconnect(tester);
  });

  testWidgets('an app the session lets into the tunnel keeps the answer', (
    tester,
  ) async {
    channel.routeAnswer = RouteExplanation(
      engine: RouteEngine.classifier,
      app: AppRoute(
        AppRouteVerdict.rules,
        network: AppBlockNetwork.wifi,
        pausedUntil: DateTime.utc(2100),
      ),
      verdicts: const [
        RouteVerdict(
          address: '198.51.100.7',
          direction: RouteDirection.bypass,
          reason: RouteReason.byDefault,
        ),
      ],
    );
    await open(tester);

    await ask(tester, '198.51.100.7');

    expect(find.text(l10n.routeCheckAppRules), findsOneWidget);
    expect(find.text(l10n.routeCheckAppAllowedWifi), findsOneWidget);
    expect(
      find.textContaining(l10n.routeCheckAppPaused('|').split('|').first),
      findsOneWidget,
    );
    expect(find.text(l10n.ruleDirectionBypass), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('what the verdict of an app rests on is said under it', (
    tester,
  ) async {
    RouteExplanation answering(AppRoute app) => RouteExplanation(
      engine: RouteEngine.classifier,
      app: app,
      verdicts: const [
        RouteVerdict(
          address: '198.51.100.7',
          direction: RouteDirection.bypass,
          reason: RouteReason.byDefault,
        ),
      ],
    );
    await open(tester);

    channel.routeAnswer = answering(
      const AppRoute(AppRouteVerdict.bypass, owner: 'com.example.game'),
    );
    await ask(tester, '198.51.100.7');
    expect(find.text(l10n.routeCheckAppOwner('Puzzle Game')), findsOneWidget);

    channel.routeAnswer = answering(
      const AppRoute(AppRouteVerdict.bypass, folder: '/opt/games/'),
    );
    await ask(tester, '198.51.100.7');
    expect(find.text(l10n.routeCheckAppFolder('/opt/games/')), findsOneWidget);

    channel.routeAnswer = answering(
      const AppRoute(AppRouteVerdict.rules, leftOut: true, pending: true),
    );
    await ask(tester, '198.51.100.7');
    expect(find.text(l10n.routeCheckAppLeftOut), findsOneWidget);
    expect(find.text(l10n.routeCheckAppPending), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('a program the service said nothing about is said to be so', (
    tester,
  ) async {
    channel.routeAnswer = const RouteExplanation(
      engine: RouteEngine.service,
      verdicts: [
        RouteVerdict(
          address: '198.51.100.7',
          direction: RouteDirection.tunnel,
          reason: RouteReason.byDefault,
        ),
      ],
    );
    await open(tester);

    await tester.tap(find.text(l10n.routeCheckApp));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Puzzle Game'));
    await tester.pumpAndSettle();
    await ask(tester, '198.51.100.7');

    expect(find.text(l10n.routeCheckAppUnanswered), findsOneWidget);
    expect(find.text(l10n.ruleDirectionTunnel), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('a peer on the tunnel subnet is said to be one', (tester) async {
    channel.routeAnswer = const RouteExplanation(
      engine: RouteEngine.service,
      verdicts: [
        RouteVerdict(
          address: '10.8.1.5',
          direction: RouteDirection.tunnel,
          reason: RouteReason.tunnelSubnet,
          prefix: '10.8.1.0/24',
        ),
      ],
    );
    await open(tester);

    await ask(tester, '10.8.1.5');

    expect(
      find.text(l10n.routeCheckTunnelSubnet('10.8.1.0/24')),
      findsOneWidget,
    );
    await disconnect(tester);
  });

  testWidgets(
    'a rule another name laid on a shared address is said to be one',
    (tester) async {
      channel.routeAnswer = const RouteExplanation(
        engine: RouteEngine.service,
        verdicts: [
          RouteVerdict(
            address: '198.51.100.7',
            direction: RouteDirection.bypass,
            reason: RouteReason.rule,
            ruleKind: RuleKind.zone,
            ruleValue: 'ru',
            sharedAddress: true,
          ),
        ],
      );
      await open(tester);

      await ask(tester, 'cdn.example.com');

      expect(find.text(l10n.routeCheckSharedAddress), findsOneWidget);
      await disconnect(tester);
    },
  );

  testWidgets('what is neither a name nor an address is not sent', (
    tester,
  ) async {
    await open(tester);

    await ask(tester, 'not a name');

    expect(find.text(l10n.routeCheckInvalid), findsOneWidget);
    expect(channel.routeQuestions, isEmpty);
    await disconnect(tester);
  });

  testWidgets('an engine that cannot say is said to be one', (tester) async {
    await open(tester);

    await ask(tester, '198.51.100.7');

    expect(looked, isEmpty);
    expect(find.text(l10n.routeCheckNoEngine), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('a name is compared with the network and a stub is named', (
    tester,
  ) async {
    channel.comparisonAnswer = const ResolverComparison(
      tunnel: ResolverSide(
        status: ResolverStatus.answered,
        resolver: '9.9.9.9',
        addresses: ['104.16.0.1'],
      ),
      network: ResolverSide(
        status: ResolverStatus.answered,
        resolver: '192.168.1.1',
        addresses: ['10.10.34.36'],
      ),
    );
    await open(tester);

    await ask(tester, 'blocked.example');

    expect(channel.comparisonQuestions, [('blocked.example', '9.9.9.9')]);
    expect(find.text(l10n.routeCheckResolversSpoofs), findsOneWidget);
    expect(find.text('10.10.34.36'), findsOneWidget);
    expect(find.text('192.168.1.1'), findsOneWidget);
    expect(find.text(l10n.routeCheckResolversNote), findsOneWidget);
    await disconnect(tester);
  });

  testWidgets('a family one resolver failed is said to be missing', (
    tester,
  ) async {
    channel.comparisonAnswer = const ResolverComparison(
      tunnel: ResolverSide(
        status: ResolverStatus.answered,
        resolver: '9.9.9.9',
        addresses: ['104.16.0.1'],
        rcodeA: rcodeSuccess,
      ),
      network: ResolverSide(
        status: ResolverStatus.answered,
        resolver: '192.168.1.1',
        addresses: ['2606:4700::1'],
        rcodeA: rcodeServerFailure,
        rcodeAaaa: rcodeSuccess,
      ),
    );
    await open(tester);

    await ask(tester, 'example.com');

    expect(
      find.text(l10n.routeCheckAnswerPartialSilent('IPv6 (AAAA)')),
      findsOneWidget,
    );
    expect(
      find.text(
        l10n.routeCheckAnswerPartialRefused('IPv4 (A)', rcodeServerFailure),
      ),
      findsOneWidget,
    );
    await disconnect(tester);
  });

  testWidgets('an answer cut short is no block', (tester) async {
    channel.comparisonAnswer = const ResolverComparison(
      tunnel: ResolverSide(
        status: ResolverStatus.answered,
        resolver: '9.9.9.9',
        addresses: ['104.16.0.1'],
      ),
      network: ResolverSide(
        status: ResolverStatus.answered,
        resolver: '192.168.1.1',
        truncated: true,
      ),
    );
    await open(tester);

    await ask(tester, 'example.com');

    expect(find.text(l10n.routeCheckResolversTruncated), findsOneWidget);
    expect(find.text(l10n.routeCheckAnswerTruncated), findsOneWidget);
    expect(find.text(l10n.routeCheckResolversBlocks), findsNothing);
    await disconnect(tester);
  });

  testWidgets('an address has no name to ask resolvers about', (tester) async {
    await open(tester);

    await ask(tester, '198.51.100.7');

    expect(channel.comparisonQuestions, isEmpty);
    expect(find.text(l10n.routeCheckResolvers), findsNothing);
    await disconnect(tester);
  });

  testWidgets('a session that cannot compare says so', (tester) async {
    await open(tester);

    await ask(tester, 'example.com');

    expect(find.text(l10n.routeCheckResolversUnavailable), findsOneWidget);
    await disconnect(tester);
  });
}
