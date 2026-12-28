import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/traffic/dns_transport_effect.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/tunnel_exit_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/ipv6_in_effect_caption.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/session_state_card.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  /// Overridden: the real answer is drawn from a server, a protocol and a policy.
  late bool asksTheNetwork;
  late bool asksByRule;

  late DnsTransportEffect transport;

  late UnusedTunnel unused;

  late Ipv6InEffect ipv6;

  late TunnelExit? exit;

  /// The empty-tunnel row reads the policy to tell an idle default from one that
  /// an application list points past.
  late TrafficPolicy policy;
  late bool onDesktop;

  /// Read for its protocol: only the WireGuard family asks the network's DNS.
  late Server? server;

  late Server? owner;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    asksTheNetwork = false;
    asksByRule = false;
    transport = DnsTransportEffect.off;
    unused = UnusedTunnel.no;
    ipv6 = (
      mode: Ipv6Mode.block,
      onXray: false,
      ownRoutes: false,
      next: null,
      unread: false,
    );
    exit = null;
    policy = TrafficPolicy.empty;
    onDesktop = false;
    server = null;
    owner = null;
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        namesAskedOnTheNetworkProvider.overrideWith((ref) => asksTheNetwork),
        namesAskedByRuleProvider.overrideWith((ref) => asksByRule),
        dnsTransportEffectStateProvider.overrideWith((ref) => transport),
        unusedTunnelProvider.overrideWith((ref) => unused),
        ipv6InEffectProvider.overrideWith((ref) => ipv6),
        tunnelExitProvider.overrideWith((ref) async => exit),
        effectiveTrafficPolicyProvider.overrideWith((ref) => policy),
        onDesktopHostProvider.overrideWith((ref) => onDesktop),
        activeServerProvider.overrideWith((ref) => server),
        foreignSettingsOwnerProvider.overrideWith((ref) => owner),
        nameBypassSessionProvider.overrideWith((ref) => false),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<AppLocalizations> pump(WidgetTester tester) async {
    late AppLocalizations l10n;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                l10n = AppLocalizations.of(context);
                return const SessionStateCard();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return l10n;
  }

  testWidgets('a session under the settings of another server names it, and '
      'one that is down does not', (tester) async {
    owner = decodeServer(
      id: 'a',
      json: amneziaServerJson(name: 'Home'),
    );
    final l10n = await pump(tester);
    expect(find.text(l10n.sessionSettingsKept), findsNothing);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pumpAndSettle();

    expect(find.text(l10n.sessionSettingsKept), findsOne);
    expect(find.text('Home'), findsOne);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
    expect(find.text(l10n.sessionSettingsKept), findsNothing);
  });

  /// The paragraph unfolds in place and stands in the tree from the third frame.
  Future<void> unfold(WidgetTester tester) async {
    await tester.tap(find.byIcon(AppIcons.expand));
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The subscription starts the platform sending, so the card is built first.
  Future<void> emit(
    WidgetTester tester, {
    required NameSource source,
    int crowdedFlows = 0,
    PostQuantumState postQuantum = PostQuantumState.off,
    StrictSplitState strictSplit = StrictSplitState.off,
  }) async {
    channel.emitStatistics(
      receivedBytes: 1,
      sentBytes: 1,
      nameSource: source,
      crowdedFlows: crowdedFlows,
      postQuantum: postQuantum,
      strictSplit: strictSplit,
    );
    // Two frames: one delivers the sample, the next renders the derived provider.
    await tester.pump();
    await tester.pump();
  }

  group('whether anything enters the tunnel', () {
    testWidgets('a tunnel nobody sends traffic into is named', (tester) async {
      unused = UnusedTunnel.carriesNothing;
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateTunnelEmpty), findsOne);
    });

    testWidgets('a default this engine cannot carry says so', (tester) async {
      unused = UnusedTunnel.choiceIgnored;
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateDefaultIdle), findsOne);
      expect(find.text(l10n.sessionStateTunnelEmpty), findsNothing);
    });

    testWidgets('an application list the default empties is named as such', (
      tester,
    ) async {
      unused = UnusedTunnel.carriesNothing;
      policy = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: ['org.example.browser'],
      );
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateTunnelEmpty), findsOne);
      await unfold(tester);
      expect(find.text(l10n.sessionStateTunnelEmptyAppsMessage), findsOne);
      expect(find.text(l10n.sessionStateTunnelEmptyMessage), findsNothing);
    });

    testWidgets(
      'an idle default with no application list keeps the plain reason',
      (tester) async {
        unused = UnusedTunnel.carriesNothing;
        final l10n = await pump(tester);

        await unfold(tester);
        expect(find.text(l10n.sessionStateTunnelEmptyMessage), findsOne);
        expect(
          find.text(l10n.sessionStateTunnelEmptyAppsMessage),
          findsNothing,
        );
      },
    );

    testWidgets('nothing is claimed while the tunnel carries', (tester) async {
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateTunnelEmpty), findsNothing);
      expect(find.text(l10n.sessionStateDefaultIdle), findsNothing);
    });
  });

  group('the second address family', () {
    testWidgets('through the tunnel is named', (tester) async {
      ipv6 = (
        mode: Ipv6Mode.tunnel,
        onXray: false,
        ownRoutes: false,
        next: null,
        unread: false,
      );
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateIpv6Tunnel), findsOne);
      expect(find.text(l10n.sessionStateIpv6Bypass), findsNothing);
    });

    testWidgets('past the tunnel is named', (tester) async {
      ipv6 = (
        mode: Ipv6Mode.bypass,
        onXray: false,
        ownRoutes: false,
        next: null,
        unread: false,
      );
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateIpv6Bypass), findsOne);
      await unfold(tester);
      expect(find.text(l10n.sessionStateIpv6BypassMessage), findsOne);
    });

    testWidgets('the default of dropping it says nothing', (tester) async {
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateIpv6Tunnel), findsNothing);
      expect(find.text(l10n.sessionStateIpv6Bypass), findsNothing);
    });

    for (final mode in [Ipv6Mode.tunnel, Ipv6Mode.bypass]) {
      testWidgets('a session nobody can read is not given the next '
          'connection\'s mode, ${mode.name}', (tester) async {
        ipv6 = (
          mode: mode,
          onXray: false,
          ownRoutes: false,
          next: null,
          unread: true,
        );
        final l10n = await pump(tester);

        expect(find.text(l10n.sessionStateIpv6Unread), findsOne);
        expect(find.text(l10n.sessionStateIpv6Tunnel), findsNothing);
        expect(find.text(l10n.sessionStateIpv6Bypass), findsNothing);
        await unfold(tester);
        expect(
          find.text(
            l10n.connectionIpv6InEffectUnread(ipv6StateLabel(l10n, mode)),
          ),
          findsOne,
        );
      });
    }

    testWidgets('the running session is named, not the mode after a '
        'reconnect', (tester) async {
      ipv6 = (
        mode: Ipv6Mode.block,
        onXray: false,
        ownRoutes: false,
        next: Ipv6Mode.bypass,
        unread: false,
      );
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateIpv6Bypass), findsNothing);
    });

    testWidgets('a config routing only its own addresses says nothing', (
      tester,
    ) async {
      ipv6 = (
        mode: Ipv6Mode.bypass,
        onXray: false,
        ownRoutes: true,
        next: null,
        unread: false,
      );
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateIpv6Bypass), findsNothing);
    });
  });

  group('the strict mode of the session', () {
    testWidgets('one in force says nothing beside its switch', (tester) async {
      final l10n = await pump(tester);
      await emit(
        tester,
        source: NameSource.unknown,
        strictSplit: StrictSplitState.active,
      );

      expect(find.text(l10n.sessionStateStrictSplitUnsupported), findsNothing);
    });

    testWidgets('one the system cannot hold is named, with why', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emit(
        tester,
        source: NameSource.unknown,
        strictSplit: StrictSplitState.unsupported,
      );

      expect(find.text(l10n.sessionStateStrictSplitUnsupported), findsOne);
      await unfold(tester);
      expect(
        find.text(l10n.sessionStateStrictSplitUnsupportedMessage),
        findsOne,
      );
    });

    testWidgets('one cutting the listed apps off is named, with the way out', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emit(
        tester,
        source: NameSource.unknown,
        strictSplit: StrictSplitState.blind,
      );

      expect(find.text(l10n.sessionStateStrictSplitBlind), findsOne);
      await unfold(tester);
      expect(find.text(l10n.sessionStateStrictSplitBlindMessage), findsOne);
    });
  });

  group('the blocked apps of the session', () {
    setUp(() => onDesktop = true);

    Future<void> report(
      WidgetTester tester,
      AppBlockState state, [
      AppBlockShortfall? shortfall,
    ]) async {
      container.read(appBlockStateControllerProvider.notifier).report(state);
      container
          .read(appBlockShortfallControllerProvider.notifier)
          .report(shortfall);
      await tester.pump();
    }

    testWidgets('a block that holds every app says nothing', (tester) async {
      final l10n = await pump(tester);
      await report(tester, AppBlockState.active);

      expect(find.text(l10n.sessionStateAppBlockShort(1, 3)), findsNothing);
      expect(find.text(l10n.sessionStateTitle), findsNothing);
    });

    testWidgets('a block that left apps out counts them, with why', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await report(tester, AppBlockState.active, (named: 1, asked: 3));

      expect(find.text(l10n.sessionStateAppBlockShort(1, 3)), findsOne);
      await unfold(tester);
      expect(find.text(l10n.sessionStateAppBlockShortMessage), findsOne);
    });
  });

  group('the programs the kill switch holds', () {
    setUp(() => onDesktop = true);

    Future<void> report(
      WidgetTester tester,
      KillSwitchState state, {
      required int programs,
    }) async {
      container.read(killSwitchStateControllerProvider.notifier).report(state);
      container
          .read(killSwitchProgramsControllerProvider.notifier)
          .report(programs);
      await tester.pump();
    }

    testWidgets('a set narrowed to the chosen programs counts them', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await report(tester, KillSwitchState.blocking, programs: 2);

      expect(find.text(l10n.sessionStateKillSwitchPrograms(2)), findsOne);
    });

    testWidgets('a set holding the whole machine names no programs', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await report(tester, KillSwitchState.blocking, programs: 0);

      expect(find.text(l10n.sessionStateKillSwitchBlocking), findsOne);
      expect(find.text(l10n.sessionStateKillSwitchPrograms(0)), findsNothing);
    });
  });

  group('the post-quantum key of the session', () {
    Future<void> openDetails(WidgetTester tester, AppLocalizations l10n) async {
      await unfold(tester);
    }

    testWidgets('a session that did not ask says nothing', (tester) async {
      final l10n = await pump(tester);
      await emit(tester, source: NameSource.unknown);

      expect(find.text(l10n.sessionStatePostQuantumActive), findsNothing);
      expect(find.text(l10n.sessionStatePostQuantumFallback), findsNothing);
    });

    testWidgets('the derived key is named, with what it guards', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emit(
        tester,
        source: NameSource.unknown,
        postQuantum: PostQuantumState.active,
      );

      expect(find.text(l10n.sessionStatePostQuantumActive), findsOne);
      await openDetails(tester, l10n);
      expect(find.text(l10n.sessionStatePostQuantumActiveMessage), findsOne);
    });

    testWidgets('an exchange that did not finish is said plainly', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emit(
        tester,
        source: NameSource.unknown,
        postQuantum: PostQuantumState.fallback,
      );

      expect(find.text(l10n.sessionStatePostQuantumFallback), findsOne);
      expect(find.text(l10n.sessionStatePostQuantumActive), findsNothing);
    });

    testWidgets('an XRay session names the key share its handshake agreed on', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emit(
        tester,
        source: NameSource.unknown,
        postQuantum: PostQuantumState.keyShareHybrid,
      );

      expect(find.text(l10n.sessionStateKeyShareHybrid), findsOne);
      await openDetails(tester, l10n);
      expect(find.text(l10n.sessionStateKeyShareHybridMessage), findsOne);
      expect(find.text(l10n.sessionStatePostQuantumActive), findsNothing);
    });

    testWidgets('a classical key share is said plainly', (tester) async {
      final l10n = await pump(tester);
      await emit(
        tester,
        source: NameSource.unknown,
        postQuantum: PostQuantumState.keyShareClassical,
      );

      expect(find.text(l10n.sessionStateKeyShareClassical), findsOne);
      expect(find.text(l10n.sessionStateKeyShareHybrid), findsNothing);
    });
  });

  group('where the names of a session come from', () {
    testWidgets('nothing is claimed where nothing answers', (tester) async {
      final l10n = await pump(tester);
      await emit(tester, source: NameSource.unknown);

      expect(find.text(l10n.sessionStateNamesFromResolver), findsNothing);
      expect(find.text(l10n.sessionStateNamesSniffed), findsNothing);
    });

    testWidgets('a resolver of the tunnel is named as such', (tester) async {
      final l10n = await pump(tester);
      await emit(tester, source: NameSource.resolver);

      expect(find.text(l10n.sessionStateNamesFromResolver), findsOne);
    });

    testWidgets('a resolver nobody asks is said out loud', (tester) async {
      final l10n = await pump(tester);
      await emit(tester, source: NameSource.ignored);

      expect(find.text(l10n.sessionStateNamesIgnored), findsOne);
    });

    testWidgets('reading each connection is said out loud', (tester) async {
      final l10n = await pump(tester);
      await emit(tester, source: NameSource.sniffed);

      expect(find.text(l10n.sessionStateNamesSniffed), findsOne);
    });

    testWidgets('flows that went without a rule are counted', (tester) async {
      final l10n = await pump(tester);
      await emit(tester, source: NameSource.resolver);

      expect(find.text(l10n.sessionStateRulesSkipped(2)), findsNothing);

      await emit(tester, source: NameSource.resolver, crowdedFlows: 2);
      expect(find.text(l10n.sessionStateRulesSkipped(2)), findsOne);
    });
  });

  group('where the names of a session were asked', () {
    /// Reported while connecting: `connected` starts the session clock, a periodic
    /// timer the test would end holding.
    Future<void> emitResolver(
      WidgetTester tester,
      ResolverState resolver,
    ) async {
      container.read(connectionStateControllerProvider);
      channel.emitStatus(ConnectionStatus.connecting, resolver: resolver);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('a session that asked for no resolver says nothing', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emitResolver(tester, ResolverState.off);

      expect(find.text(l10n.sessionStateResolverNoLocal), findsNothing);
      expect(find.text(l10n.sessionStateResolverFailed), findsNothing);
      expect(find.text(l10n.sessionStateResolverLocal), findsNothing);
    });

    testWidgets('a network with no resolver of its own is said out loud', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emitResolver(tester, ResolverState.noLocalResolver);

      expect(find.text(l10n.sessionStateResolverNoLocal), findsOne);
    });

    testWidgets('a resolver that did not come up is said out loud', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emitResolver(tester, ResolverState.failed);

      expect(find.text(l10n.sessionStateResolverFailed), findsOne);
    });

    testWidgets('a resolver with nothing leaving the tunnel says nothing', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emitResolver(tester, ResolverState.active);

      expect(find.text(l10n.sessionStateResolverLocal), findsNothing);
    });

    testWidgets('names asked on the network are said out loud', (tester) async {
      asksTheNetwork = true;
      final l10n = await pump(tester);
      await emitResolver(tester, ResolverState.active);

      expect(find.text(l10n.sessionStateResolverLocal), findsOne);
    });

    testWidgets('rules naming a resolver are said out loud', (tester) async {
      asksByRule = true;
      final l10n = await pump(tester);
      await emitResolver(tester, ResolverState.active);

      expect(find.text(l10n.sessionStateResolverRules), findsOne);
    });
  });

  group('how the rules by name act', () {
    Future<void> emitRouting(
      WidgetTester tester,
      NameRoutingState routing,
    ) async {
      container.read(connectionStateControllerProvider);
      channel.emitStatus(ConnectionStatus.connecting, nameRouting: routing);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('rules acting for every address say so', (tester) async {
      final l10n = await pump(tester);
      await emitRouting(tester, NameRoutingState.active);

      expect(find.text(l10n.sessionStateNamesActing), findsOne);
      expect(find.text(l10n.sessionStateNamesPartly), findsNothing);
    });

    testWidgets('answers that went out without their route are said apart', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emitRouting(tester, NameRoutingState.degraded);

      expect(find.text(l10n.sessionStateNamesPartly), findsOne);
      expect(find.text(l10n.sessionStateNamesActing), findsNothing);
      expect(find.text(l10n.sessionStateNamesIdle), findsNothing);
    });

    testWidgets('a set the service lays again says so, not «reconnect»', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emitRouting(tester, NameRoutingState.retrying);

      expect(find.text(l10n.sessionStateNamesIdle), findsOne);
      await unfold(tester);
      expect(find.text(l10n.sessionStateRoutesOwedMessage), findsOne);
      expect(find.text(l10n.splitRuleIdleMessage), findsNothing);
    });
  });

  group("names under the network's DNS", () {
    setUp(() {
      onDesktop = true;
      server = decodeServer(id: 'a', json: amneziaServerJson());
      policy = TrafficPolicy(systemDns: true);
    });

    /// What the service reported for this mode on a network without IPv6: the
    /// guard in place and the routes to the network's resolvers short.
    Future<void> emitSession(WidgetTester tester, DnsGuard guard) async {
      container.read(connectionStateControllerProvider);
      channel.emitStatus(
        ConnectionStatus.connecting,
        dnsGuard: guard,
        nameRouting: NameRoutingState.failed,
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('are said to go to the network, not into the tunnel', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emitSession(tester, DnsGuard.active);

      expect(find.text(l10n.dnsSystemTitle), findsOne);
      expect(find.text(l10n.sessionStateNamesInside), findsNothing);
      expect(find.text(l10n.sessionStateNamesIdle), findsNothing);
    });

    testWidgets('a guard that did not go in is still said out loud', (
      tester,
    ) async {
      final l10n = await pump(tester);
      await emitSession(tester, DnsGuard.failed);

      expect(find.text(l10n.sessionStateNamesLeaking), findsOne);
      expect(find.text(l10n.dnsSystemTitle), findsNothing);
    });

    testWidgets('an XRay session leaves the rows to the rules', (tester) async {
      server = decodeServer(id: 'x', json: xrayServerJson());
      final l10n = await pump(tester);
      await emitSession(tester, DnsGuard.active);

      expect(find.text(l10n.dnsSystemTitle), findsNothing);
      expect(find.text(l10n.sessionStateNamesInside), findsOne);
    });
  });

  group('how the names of a session were carried', () {
    Future<void> openDetails(WidgetTester tester, AppLocalizations l10n) async {
      await unfold(tester);
    }

    testWidgets('the open transport says nothing', (tester) async {
      transport = DnsTransportEffect.off;
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateResolverTransportIdle), findsNothing);
      expect(
        find.text(l10n.sessionStateResolverEncrypted(l10n.dnsTransportPlain)),
        findsNothing,
      );
    });

    testWidgets('an encrypted one is named, and so is the way out', (
      tester,
    ) async {
      transport = DnsTransportEffect.throughTheTunnel;
      final l10n = await pump(tester);

      expect(
        find.text(l10n.sessionStateResolverEncrypted(l10n.dnsTransportPlain)),
        findsOne,
      );
      await openDetails(tester, l10n);
      expect(find.text(l10n.dnsTransportThroughTheTunnel), findsOne);
    });

    testWidgets('a transport that reaches nothing is said out loud', (
      tester,
    ) async {
      transport = DnsTransportEffect.xrayNoTls;
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateResolverTransportIdle), findsOne);
      await openDetails(tester, l10n);
      expect(find.text(l10n.dnsTransportXrayNoTls), findsOne);
    });

    testWidgets('it is reported with no resolver of ours in the session', (
      tester,
    ) async {
      transport = DnsTransportEffect.xrayPastTheTunnel;
      final l10n = await pump(tester);

      await openDetails(tester, l10n);
      expect(find.text(l10n.dnsTransportXrayPastTheTunnel), findsOne);
      expect(find.text(l10n.sessionStateResolverFailed), findsNothing);
    });
  });

  group('where this application leaves', () {
    Future<void> openDetails(WidgetTester tester, AppLocalizations l10n) async {
      await unfold(tester);
    }

    testWidgets('an exit through the server is said', (tester) async {
      exit = TunnelExit.throughServer;
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateExitThrough), findsOne);
    });

    testWidgets('an exit past the tunnel is said', (tester) async {
      exit = TunnelExit.pastTunnel;
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateExitPast), findsOne);
      await openDetails(tester, l10n);
      expect(find.text(l10n.sessionStateExitPastMessage), findsOne);
    });

    testWidgets('a server the policy sends past is not a leak', (tester) async {
      exit = TunnelExit.pastByPolicy;
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateExitByPolicy), findsOne);
      expect(find.text(l10n.sessionStateExitPast), findsNothing);
      await openDetails(tester, l10n);
      expect(find.text(l10n.sessionStateExitByPolicyMessage), findsOne);
    });

    testWidgets('an exit past a tunnel nothing enters is left to that row', (
      tester,
    ) async {
      exit = TunnelExit.pastTunnel;
      unused = UnusedTunnel.carriesNothing;
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateExitPast), findsNothing);
      expect(find.text(l10n.sessionStateTunnelEmpty), findsOne);
    });

    testWidgets('a server without SSH access says there is no check', (
      tester,
    ) async {
      exit = TunnelExit.noAccess;
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateExitUnchecked), findsOne);
      await openDetails(tester, l10n);
      expect(find.text(l10n.sessionStateExitNoAccessMessage), findsOne);
    });

    testWidgets('nothing is said before the server answers', (tester) async {
      final l10n = await pump(tester);

      expect(find.text(l10n.sessionStateExitThrough), findsNothing);
      expect(find.text(l10n.sessionStateExitUnchecked), findsNothing);
    });
  });
}
