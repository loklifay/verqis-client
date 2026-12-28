import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/resolver_check.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/dns_pair_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_status_pill.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String _main = '192.0.2.53';
const String _spare = '198.51.100.53';

const ResolverCheck _answers = ResolverCheck(
  first: Duration(milliseconds: 84),
  repeat: Duration(milliseconds: 19),
);

const ResolverCheck _foreign = ResolverCheck(
  failedAt: ResolverStage.certificate,
  failure: ResolverStageFailure.name,
  issuedTo: 'dns.example.net',
);

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late bool quicChecked;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    quicChecked = true;
    channel = FakeTunnelChannel()
      ..resolverChecks = {_main: _answers, _spare: _foreign};
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestStores().overrides,
        ...TestService(channel: channel).overrides,
        quicPairCheckedProvider.overrideWith((ref) => quicChecked),
        currentNetworkProvider.overrideWith(
          (ref) async => (
            fingerprint: const NetworkFingerprint(
              transport: NetworkTransport.wifi,
              subnet: '192.168.0.0/24',
              gateway: '192.168.0.1',
            ),
            name: null,
            metered: false,
            routerMac: null,
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpDns(
    WidgetTester tester, {
    Size size = const Size(420, 2400),
    bool connected = true,
  }) async {
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(
          const Server(
            id: 'a',
            name: 'Berlin',
            hostName: '203.0.113.10',
            containers: [],
          ),
        );
    await container.read(trafficPolicyControllerProvider.future);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setDnsTransport(DnsTransport.https);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.dns);
    await tester.pumpAndSettle();
    if (connected) {
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'a'),
      );
      await tester.pump();
      await tester.pump();
    }
  }

  /// The clock of a live session never settles.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> hangUp(WidgetTester tester) async {
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  }

  Future<void> typePair(
    WidgetTester tester, {
    String primary = _main,
    String secondary = _spare,
  }) async {
    await tester.enterText(
      find.widgetWithText(AppTextField, l10n.dnsPrimary),
      primary,
    );
    await tester.enterText(
      find.widgetWithText(AppTextField, l10n.dnsSecondary),
      secondary,
    );
    await settle(tester);
  }

  Finder checkButton() => find.byWidgetPredicate(
    (widget) =>
        widget is AppSquareButton &&
        (widget.label == l10n.dnsPairCheck ||
            widget.label == l10n.dnsUpstreamRecheck),
  );

  Future<void> check(WidgetTester tester) async {
    await tester.tap(checkButton());
    await settle(tester);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(AppButton, l10n.dnsPairSave));
    await settle(tester);
  }

  (String?, String?) stored() {
    final policy = container.read(trafficPolicyControllerProvider).value;
    return (policy?.primaryDns, policy?.secondaryDns);
  }

  testWidgets('the scene stands only while the fields depart from the stored '
      'pair', (tester) async {
    await pumpDns(tester, connected: false);
    expect(find.text(l10n.dnsPairTitle), findsNothing);
    expect(find.widgetWithText(AppButton, l10n.dnsPairSave), findsNothing);

    await typePair(tester);
    expect(find.text(l10n.dnsPairTitle), findsOneWidget);
    expect(find.text(l10n.dnsPairNoSession), findsOneWidget);
    expect(tester.widget<AppSquareButton>(checkButton()).onPressed, isNull);
    expect(stored(), (null, null));

    await tester.tap(find.widgetWithText(AppButton, l10n.commonCancel));
    await tester.pumpAndSettle();

    expect(find.text(l10n.dnsPairTitle), findsNothing);
    expect(
      tester
          .widgetList<AppTextField>(find.byType(AppTextField))
          .map((field) => field.controller?.text),
      ['', ''],
      reason: 'the fields show what is stored again',
    );
  });

  testWidgets('each address is told by the stage it stopped at', (
    tester,
  ) async {
    await pumpDns(tester);
    await typePair(tester);
    await check(tester);

    expect(
      find.text(l10n.dnsPairAnswered(l10n.dnsTransportHttps, 1, 2)),
      findsOneWidget,
    );
    expect(
      find.text(
        l10n.dnsPairTimes(l10n.dnsMeasureMs(84), l10n.dnsMeasureMs(19)),
      ),
      findsOneWidget,
    );
    expect(
      find.text(l10n.dnsPairCertificateName('dns.example.net', _spare)),
      findsOneWidget,
    );
    expect(
      tester
          .widgetList<AppStatusPill>(find.byType(AppStatusPill))
          .map((pill) => pill.text),
      [l10n.dnsPairAnswers, l10n.dnsUpstreamResolverSilent],
    );
    expect(find.text(l10n.dnsPairActs), findsOneWidget);
    expect(
      find.text(l10n.dnsPairScope('Berlin', l10n.networkTransportWifi)),
      findsOneWidget,
    );
    expect(stored(), (null, null));

    await hangUp(tester);
    expect(
      find.text(l10n.dnsPairCertificateName('dns.example.net', _spare)),
      findsNothing,
      reason: 'the reading belongs to the session it was taken through',
    );
  });

  group('over DNS-over-QUIC', () {
    Future<void> pumpQuic(WidgetTester tester) async {
      await pumpDns(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setDnsTransport(DnsTransport.quic);
      await typePair(tester);
    }

    testWidgets('the handshake is told as QUIC, a silent port as UDP', (
      tester,
    ) async {
      channel.resolverChecks = {
        _main: const ResolverCheck(
          failedAt: ResolverStage.connection,
          failure: ResolverStageFailure.silent,
        ),
        _spare: const ResolverCheck(failedAt: ResolverStage.tls),
      };
      await pumpQuic(tester);
      await check(tester);

      expect(find.text(l10n.dnsPairUdpSilent(853)), findsOneWidget);
      expect(find.text(l10n.dnsPairQuicFailed(853)), findsOneWidget);
      expect(find.text(l10n.dnsStageQuic), findsNWidgets(2));
      expect(find.text(l10n.dnsStageTls), findsNothing);
      await hangUp(tester);
    });

    testWidgets('a side with no QUIC client offers no check', (tester) async {
      quicChecked = false;
      await pumpQuic(tester);

      expect(find.text(l10n.dnsPairNoQuic), findsOneWidget);
      expect(tester.widget<AppSquareButton>(checkButton()).onPressed, isNull);
      await hangUp(tester);
    });
  });

  testWidgets('a pair with a failed address is stored only past a warning', (
    tester,
  ) async {
    await pumpDns(tester);
    await typePair(tester);
    await check(tester);

    await save(tester);
    expect(find.text(l10n.dnsPairSaveOne(_spare)), findsOneWidget);
    await tester.tap(find.widgetWithText(AppButton, l10n.commonCancel).last);
    await settle(tester);
    expect(stored(), (null, null));
    expect(find.text(l10n.dnsPairTitle), findsOneWidget);

    await save(tester);
    await tester.tap(find.text(l10n.dnsUpstreamSaveAnyway));
    await settle(tester);

    expect(stored(), (_main, _spare));
    expect(find.text(l10n.dnsPairTitle), findsNothing);
    await hangUp(tester);
  });

  testWidgets('a pair nobody checked is stored without a question', (
    tester,
  ) async {
    await pumpDns(tester, connected: false);
    await typePair(tester);
    await save(tester);

    expect(stored(), (_main, _spare));
    expect(find.text(l10n.dnsPairSaveTitle), findsNothing);
  });

  testWidgets('a name in a field is refused on saving, not while typed', (
    tester,
  ) async {
    await pumpDns(tester, connected: false);
    await typePair(tester, secondary: 'dns.example.net');
    expect(find.text(l10n.dnsResolverInvalid), findsNothing);

    await save(tester);

    expect(find.text(l10n.dnsResolverInvalid), findsOneWidget);
    expect(stored(), (null, null));
  });

  testWidgets('leaving the screen asks about the pair first', (tester) async {
    await pumpDns(tester, connected: false);
    await typePair(tester);
    String location() => container.read(routerProvider).state.uri.path;

    container.read(routerProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
    expect(find.text(l10n.dnsPairLeaveTitle), findsOneWidget);
    await tester.tap(find.text(l10n.dnsPairStay));
    await tester.pumpAndSettle();
    expect(location(), AppRoutes.dns);
    expect(find.text(l10n.dnsPairTitle), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.dnsPairLeave));
    await tester.pumpAndSettle();

    expect(location(), AppRoutes.settings);
    expect(stored(), (null, null));
  });

  testWidgets('another transport is tried in a sheet, the choice stays', (
    tester,
  ) async {
    await pumpDns(tester);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setResolvers(primary: _main, secondary: _spare);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(AppButton, l10n.dnsTransportTry));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.dnsTransportTls).last);
    await tester.pumpAndSettle();
    expect(find.text(l10n.dnsTransportTryUnchecked), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(l10n.dnsPairCheck));
    await tester.pump();
    await tester.pump();

    expect(
      find.text(l10n.dnsPairAnswered(l10n.dnsTransportTls, 1, 2)),
      findsOneWidget,
    );
    expect(
      container.read(trafficPolicyControllerProvider).value?.dnsTransport,
      DnsTransport.https,
    );
    await hangUp(tester);
  });

  testWidgets('a stored pair leaves without a question', (tester) async {
    await pumpDns(tester, connected: false);

    container.read(routerProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();

    expect(find.text(l10n.dnsPairLeaveTitle), findsNothing);
    expect(container.read(routerProvider).state.uri.path, AppRoutes.settings);
  });

  testWidgets('streamer mode covers the server in the scope of the reading', (
    tester,
  ) async {
    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setEnabled(enabled: true);
    await privacy.setCategory(PrivacyCategory.names, hidden: true);
    await pumpDns(tester);
    await typePair(tester);
    await check(tester);

    expect(find.textContaining('Berlin'), findsNothing);
    await hangUp(tester);
  });

  for (final (name, language, scale) in [
    ('large text', AppLanguage.german, 2.0),
    ('a script from the right', AppLanguage.arabic, 1.0),
  ]) {
    testWidgets('the scene fits a narrow screen in $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await container
          .read(languageControllerProvider.notifier)
          .select(language);
      l10n = await AppLocalizations.delegate.load(
        Locale(language.languageCode ?? 'en'),
      );
      addTearDown(
        () async =>
            l10n = await AppLocalizations.delegate.load(const Locale('en')),
      );
      await pumpDns(tester, size: const Size(340, 4800));
      await typePair(tester);
      await check(tester);

      expect(find.text(l10n.dnsPairAnswers), findsOneWidget);
      expect(tester.takeException(), isNull);
      await hangUp(tester);
    });
  }
}
