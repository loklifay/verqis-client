import 'dart:async';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/shared/format/byte_rate.dart';
import 'package:verqis_client/domain/connection/dual_path_mode.dart';
import 'package:verqis_client/domain/connection/freeze_probe_host.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/connection/mtu.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/features/settings/local_network_routes_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_chip_field.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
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

final class _SystemChannel extends SystemChannelDefaults {
  bool localNetwork = true;
  LocalNetworkAnswer answer = LocalNetworkAnswer.refused;
  int settingsOpened = 0;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> localNetworkGranted() async => localNetwork;

  @override
  Future<LocalNetworkAnswer> requestLocalNetwork() async {
    localNetwork = answer == LocalNetworkAnswer.granted;
    return answer;
  }

  @override
  Future<bool> openAppSettings() async {
    settingsOpened++;
    return true;
  }
}

final class _RefusingPreferences extends InMemorySharedPreferencesAsync {
  _RefusingPreferences() : super.empty();

  bool refusing = false;

  @override
  Future<bool> setBool(
    String key,
    bool value,
    SharedPreferencesOptions options,
  ) => refusing
      ? throw PlatformException(code: 'disk-full')
      : super.setBool(key, value, options);
}

void main() {
  late SharedPreferencesWithCache preferences;
  late _RefusingPreferences disk;
  late InMemorySecureStore trafficStore;
  late ProviderContainer container;
  late FakeTunnelChannel channel;
  late _SystemChannel system;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> build({
    bool ipv6AddressIssued = false,
    bool onXray = false,
    bool dualPathSupported = false,
    bool onDesktop = false,
    bool waitsForNetwork = false,
    Server? server,
    ObservedNetwork? network,
  }) async {
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        onDesktopHostProvider.overrideWithValue(onDesktop),
        ipv6AddressIssuedProvider.overrideWithValue(ipv6AddressIssued),
        activeServerOnXrayProvider.overrideWithValue(onXray),
        if (server != null) activeServerProvider.overrideWithValue(server),
        dualPathSupportedProvider.overrideWithValue(dualPathSupported),
        waitForNetworkSupportedProvider.overrideWithValue(waitsForNetwork),
        currentNetworkProvider.overrideWith((ref) async => network),
        systemChannelProvider.overrideWithValue(system),
        ...TestService(channel: channel).overrides,
        ...TestStores(trafficPolicy: trafficStore).overrides,
      ],
    );
    container.read(tunnelStatisticsControllerProvider);
  }

  setUp(() async {
    channel = FakeTunnelChannel();
    system = _SystemChannel();
    trafficStore = InMemorySecureStore();
    disk = _RefusingPreferences();
    SharedPreferencesAsyncPlatform.instance = disk;
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await build();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpConnection(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.connection);
    await tester.pumpAndSettle();
  }

  Future<void> enterMtu(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(AppTextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  Finder ipv6Choice(String title) => find.descendant(
    of: find.byType(AppChoiceTiles<Ipv6Mode>),
    matching: find.text(title),
  );

  Finder dualPathChoice(String title) => find.descendant(
    of: find.byType(AppChoiceTiles<DualPathMode>),
    matching: find.text(title),
  );

  testWidgets('the wait for a network is offered only where something waits', (
    tester,
  ) async {
    await pumpConnection(tester);
    expect(find.text(l10n.connectionWaitForNetworkTitle), findsNothing);

    container.dispose();
    await build(waitsForNetwork: true);
    await pumpConnection(tester);

    expect(find.text(l10n.connectionWaitForNetworkTitle), findsOneWidget);
  });

  testWidgets('nothing about a second channel where there can be none', (
    tester,
  ) async {
    await pumpConnection(tester);

    expect(find.text(l10n.connectionDualPathTitle), findsNothing);
    expect(find.byType(AppChoiceTiles<DualPathMode>), findsNothing);
  });

  testWidgets('the second channel starts on the mode that costs least', (
    tester,
  ) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    expect(find.byType(AppChoiceTiles<DualPathMode>), findsOneWidget);
    expect(
      container.read(dualPathControllerProvider),
      DualPathMode.handover,
      reason: 'the second link exists for the seconds around a handover',
    );
    expect(find.text(l10n.connectionDualPathHandoverMessage), findsOneWidget);
  });

  testWidgets('a mode chosen is kept for the next connection', (tester) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    await tester.tap(dualPathChoice(l10n.connectionDualPathAlways));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.experimentalConfirm));
    await tester.pumpAndSettle();

    expect(container.read(dualPathControllerProvider), DualPathMode.always);
    expect(preferences.getString(dualPathKey), 'always');
    expect(preferences.getStringList(experimentalAcceptedKey), [
      'dualPathAlways',
    ]);
  });

  testWidgets('declining the price keeps the mode that was', (tester) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    await tester.tap(dualPathChoice(l10n.connectionDualPathAlways));
    await tester.pumpAndSettle();

    expect(find.text(l10n.experimentalDualPathMessage), findsOneWidget);
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();

    expect(container.read(dualPathControllerProvider), DualPathMode.handover);
    expect(preferences.getString(dualPathKey), isNull);
  });

  testWidgets('the price is asked once', (tester) async {
    await preferences.setStringList(experimentalAcceptedKey, [
      'dualPathAlways',
    ]);
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    await tester.tap(dualPathChoice(l10n.connectionDualPathAlways));
    await tester.pumpAndSettle();

    expect(find.text(l10n.experimentalDualPathMessage), findsNothing);
    expect(container.read(dualPathControllerProvider), DualPathMode.always);
  });

  testWidgets('what the links carried is silent until one has', (tester) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    expect(find.textContaining(l10n.connectionDualPathMetered), findsNothing);
    expect(
      find.textContaining(
        l10n.connectionDualPathCost('', '').split('  ').first,
      ),
      findsNothing,
    );
  });

  testWidgets('a second link in use says what it shows and what it cost', (
    tester,
  ) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    channel.emitStatistics(
      receivedBytes: 1,
      sentBytes: 1,
      channels: 2,
      secondChannel: SecondChannelState.using,
      secondChannelSentBytes: 2048,
      secondChannelHeld: const Duration(minutes: 12, seconds: 3),
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.connectionDualPathSending), findsOneWidget);
    expect(
      find.text(
        l10n.connectionDualPathCost('00:12:03', formatByteAmount(2048, l10n)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a packet size the second channel narrowed is reported', (
    tester,
  ) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    channel.emitStatistics(
      receivedBytes: 1,
      sentBytes: 1,
      interfaceMtu: 1220,
      soleInterfaceMtu: 1420,
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.connectionDualPathPacketSize), findsOneWidget);
  });

  testWidgets('a size nothing narrowed is not reported', (tester) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    channel.emitStatistics(
      receivedBytes: 1,
      sentBytes: 1,
      interfaceMtu: 1420,
      soleInterfaceMtu: 1420,
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.connectionDualPathPacketSize), findsNothing);
  });

  testWidgets('a second link the system refused can be asked again', (
    tester,
  ) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);
    channel.emitStatistics(
      receivedBytes: 1,
      sentBytes: 1,
      secondChannel: SecondChannelState.refused,
    );
    await tester.pumpAndSettle();

    final retry = find.widgetWithText(AppButton, l10n.commonRetry);
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pumpAndSettle();

    expect(channel.secondChannelRetries, 1);
  });

  testWidgets('a second link left unused says why', (tester) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    for (final (state, said) in [
      (SecondChannelState.waiting, l10n.connectionDualPathWaiting),
      (SecondChannelState.blocked, l10n.connectionDualPathBlocked),
      (SecondChannelState.tooSmall, l10n.connectionDualPathTooSmall),
      (SecondChannelState.noRoom, l10n.connectionDualPathNoRoom),
      (SecondChannelState.refused, l10n.connectionDualPathRefused),
      (SecondChannelState.budget, l10n.connectionDualPathBudget),
      (SecondChannelState.noPathIpv4, l10n.connectionDualPathNoPath('IPv4')),
      (SecondChannelState.noPathIpv6, l10n.connectionDualPathNoPath('IPv6')),
    ]) {
      channel.emitStatistics(
        receivedBytes: 1,
        sentBytes: 1,
        secondChannel: state,
      );
      await tester.pumpAndSettle();

      expect(find.text(said), findsOneWidget, reason: state.name);
    }

    channel.emitStatistics(
      receivedBytes: 1,
      sentBytes: 1,
      secondChannel: SecondChannelState.using,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.connectionDualPathNoRoom), findsNothing);
  });

  testWidgets('a metered second link is warned about while it carries', (
    tester,
  ) async {
    await build(dualPathSupported: true);
    await pumpConnection(tester);

    channel.emitStatistics(
      receivedBytes: 1,
      sentBytes: 1,
      channels: 2,
      secondChannelMetered: true,
      primaryChannelSentBytes: 2048,
      secondChannelSentBytes: 2048,
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.connectionDualPathMetered), findsOneWidget);
  });

  testWidgets('the screen offers the size and the reconnection', (
    tester,
  ) async {
    await pumpConnection(tester);

    expect(find.text(l10n.connectionMtuTitle), findsOneWidget);
    expect(find.text(l10n.connectionReconnectTitle), findsOneWidget);
    expect(
      container.read(reconnectControllerProvider),
      isTrue,
      reason: 'the original always reconnects, so the port starts there too',
    );
  });

  testWidgets('the size the interface carries is shown under the field', (
    tester,
  ) async {
    await pumpConnection(tester);

    channel.emitStatistics(receivedBytes: 1, sentBytes: 1, interfaceMtu: 1380);
    await tester.pumpAndSettle();

    expect(find.text(l10n.connectionMtuInUse(1380)), findsOneWidget);
  });

  testWidgets('the mode of a session nobody can read is not determined until '
      'its engine names it', (tester) async {
    await pumpConnection(tester);
    Finder well(String detail) => find.descendant(
      of: find.widgetWithText(AppStageWell, l10n.connectionIpv6Title),
      matching: find.text(detail),
    );

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump();
    expect(well(l10n.connectionIpv6Undetermined), findsOneWidget);
    expect(
      find.text(l10n.connectionIpv6InEffectUnread(l10n.connectionIpv6Blocked)),
      findsOneWidget,
    );

    channel.emitStatus(
      ConnectionStatus.connected,
      session: const RunningSession(ipv6: Ipv6Mode.bypass),
    );
    await tester.pump();
    await tester.pump();
    expect(well(l10n.connectionIpv6Bypass), findsOneWidget);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  });

  testWidgets('families sized apart are each named', (tester) async {
    await pumpConnection(tester);

    channel.emitStatistics(
      receivedBytes: 1,
      sentBytes: 1,
      interfaceMtu: 1400,
      interfaceMtuIpv4: 1420,
      interfaceMtuIpv6: 1400,
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.connectionMtuInUseByFamily(1420, 1400)), findsOne);
    expect(find.text(l10n.connectionMtuInUse(1400)), findsNothing);
  });

  testWidgets('a size by hand says XRay does not take it', (tester) async {
    await preferences.setInt(mtuKey, 1400);
    container.dispose();
    await build(onXray: true);
    await pumpConnection(tester);

    expect(find.text(l10n.connectionMtuXray), findsOneWidget);
  });

  testWidgets('a size XRay does not take is reset by its icon', (tester) async {
    await preferences.setInt(mtuKey, 1400);
    container.dispose();
    await build(onXray: true);
    await pumpConnection(tester);

    await tester.tap(find.byTooltip(l10n.commonReset));
    await tester.pumpAndSettle();

    expect(container.read(mtuControllerProvider), isNull);
    expect(find.byTooltip(l10n.commonReset), findsNothing);
  });

  testWidgets('a size the session takes offers no reset', (tester) async {
    await preferences.setInt(mtuKey, 1400);
    container.dispose();
    await build();
    await pumpConnection(tester);

    expect(find.byTooltip(l10n.commonReset), findsNothing);
  });

  testWidgets('a small size by hand says IPv6 raises it', (tester) async {
    await preferences.setInt(mtuKey, 1000);
    await preferences.setString(ipv6Key, Ipv6Mode.tunnel.name);
    container.dispose();
    await build(ipv6AddressIssued: true);
    await pumpConnection(tester);

    expect(find.text(l10n.connectionMtuRaised(minimumMtuIpv6)), findsOneWidget);
  });

  testWidgets('a size inside the range is kept for the next connection', (
    tester,
  ) async {
    await pumpConnection(tester);
    await enterMtu(tester, '1400');

    expect(container.read(mtuControllerProvider), 1400);
    expect(preferences.getInt(mtuKey), 1400);
  });

  testWidgets('a size outside the range is refused and nothing is kept', (
    tester,
  ) async {
    await pumpConnection(tester);
    await enterMtu(tester, '500');

    expect(container.read(mtuControllerProvider), isNull);
    expect(
      find.text(l10n.connectionMtuInvalid(minimumMtuIpv4, maximumMtu)),
      findsOneWidget,
    );
  });

  testWidgets('a size under the IPv6 floor is kept while the tunnel carries '
      'IPv6, and said to be raised', (tester) async {
    await build(ipv6AddressIssued: true);
    await pumpConnection(tester);
    await container
        .read(ipv6ModeControllerProvider.notifier)
        .select(Ipv6Mode.tunnel);
    await enterMtu(tester, '1200');

    expect(container.read(mtuControllerProvider), 1200);
    expect(preferences.getInt(mtuKey), 1200);
    expect(find.text(l10n.connectionMtuRaised(minimumMtuIpv6)), findsOneWidget);

    await container
        .read(ipv6ModeControllerProvider.notifier)
        .select(Ipv6Mode.block);
    await tester.pumpAndSettle();

    expect(find.text(l10n.connectionMtuRaised(minimumMtuIpv6)), findsNothing);
  });

  testWidgets('an empty field hands the size back to the configuration', (
    tester,
  ) async {
    await preferences.setInt(mtuKey, 1400);
    container.dispose();
    await build();
    await pumpConnection(tester);

    expect(container.read(mtuControllerProvider), 1400);

    await enterMtu(tester, '');

    expect(container.read(mtuControllerProvider), isNull);
    expect(preferences.getInt(mtuKey), isNull);
  });

  testWidgets('reconnection is remembered once it is switched off', (
    tester,
  ) async {
    await pumpConnection(tester);

    await tester.tap(find.byType(AppSwitch).first);
    await tester.pumpAndSettle();

    expect(container.read(reconnectControllerProvider), isFalse);
    expect(preferences.getBool(reconnectKey), isFalse);
  });

  testWidgets('the freeze check is offered only to a walk that is on', (
    tester,
  ) async {
    await pumpConnection(tester);

    expect(find.text(l10n.connectionFreezeProbeTitle), findsNothing);

    await container
        .read(connectionFallbackEnabledControllerProvider.notifier)
        .set(enabled: true);
    await tester.pumpAndSettle();

    expect(find.text(l10n.connectionFreezeProbeTitle), findsWidgets);
    expect(find.text(FreezeProbeHost.gstatic.host), findsOneWidget);
  });

  testWidgets('a freeze host chosen is kept for the next walk', (tester) async {
    await container
        .read(connectionFallbackEnabledControllerProvider.notifier)
        .set(enabled: true);
    await pumpConnection(tester);

    await tester.tap(find.text(FreezeProbeHost.cloudflare.host));
    await tester.pumpAndSettle();

    expect(
      container.read(freezeProbeHostControllerProvider),
      FreezeProbeHost.cloudflare,
    );
    expect(
      preferences.getString(freezeProbeHostKey),
      FreezeProbeHost.cloudflare.name,
    );
  });

  testWidgets('the second family starts where it already was', (tester) async {
    await pumpConnection(tester);

    expect(find.byType(AppChoiceTiles<Ipv6Mode>), findsOneWidget);
    expect(container.read(ipv6ModeControllerProvider), Ipv6Mode.block);
  });

  testWidgets('the ways to carry the family are in sight without unfolding', (
    tester,
  ) async {
    await pumpConnection(tester);

    for (final title in [
      l10n.connectionIpv6Tunnel,
      l10n.connectionIpv6Bypass,
      l10n.connectionIpv6Block,
    ]) {
      expect(ipv6Choice(title), findsOneWidget, reason: title);
    }
    expect(find.text(l10n.connectionIpv6BlockMessage), findsOneWidget);
  });

  testWidgets('a family sent past the tunnel is remembered', (tester) async {
    await pumpConnection(tester);

    await tester.tap(ipv6Choice(l10n.connectionIpv6Bypass));
    await tester.pumpAndSettle();

    expect(container.read(ipv6ModeControllerProvider), Ipv6Mode.bypass);
    expect(preferences.getString(ipv6Key), Ipv6Mode.bypass.name);
  });

  testWidgets('through the tunnel says what would make it possible', (
    tester,
  ) async {
    container.dispose();
    await build(
      server: decodeServer(id: 'server-1', json: amneziaServerJson()),
    );
    await pumpConnection(tester);

    expect(find.text(l10n.connectionIpv6TunnelUnavailable), findsOneWidget);

    await tester.tap(ipv6Choice(l10n.connectionIpv6Tunnel));
    await tester.pumpAndSettle();

    expect(container.read(ipv6ModeControllerProvider), Ipv6Mode.block);
  });

  for (final (onXray, why) in [
    (false, 'the server issued none'),
    (true, 'XRay issues none'),
  ]) {
    testWidgets('through the tunnel reads as blocked where $why', (
      tester,
    ) async {
      await preferences.setString(ipv6Key, Ipv6Mode.tunnel.name);
      container.dispose();
      await build(onXray: onXray);
      await pumpConnection(tester);

      final label = l10n.connectionIpv6Blocked;
      expect(
        find.widgetWithText(AppStageWell, label),
        findsOneWidget,
        reason: 'the stage names what the session does, not the setting',
      );
      expect(
        find.text(
          onXray
              ? l10n.connectionIpv6InEffectXray(label)
              : l10n.connectionIpv6InEffectNoAddress(label),
        ),
        findsOneWidget,
      );
      expect(container.read(ipv6ModeControllerProvider), Ipv6Mode.tunnel);
    });
  }

  testWidgets('the second channel says XRay has none', (tester) async {
    container.dispose();
    await build(
      dualPathSupported: true,
      onXray: true,
      server: decodeServer(id: 'server-1', json: xrayServerJson()),
    );
    await pumpConnection(tester);

    expect(find.text(l10n.connectionDualPathNotHere), findsOneWidget);
  });

  testWidgets('through the tunnel on XRay says no patch would make it', (
    tester,
  ) async {
    container.dispose();
    await build(
      onXray: true,
      server: decodeServer(id: 'server-1', json: xrayServerJson()),
    );
    await pumpConnection(tester);

    expect(find.text(l10n.connectionIpv6TunnelXray), findsOneWidget);
    expect(find.text(l10n.connectionIpv6TunnelUnavailable), findsNothing);
  });

  testWidgets('through the tunnel is offered once an address was issued', (
    tester,
  ) async {
    container.dispose();
    await build(ipv6AddressIssued: true);
    await pumpConnection(tester);

    expect(find.text(l10n.connectionIpv6TunnelUnavailable), findsNothing);

    await tester.tap(ipv6Choice(l10n.connectionIpv6Tunnel));
    await tester.pumpAndSettle();

    expect(container.read(ipv6ModeControllerProvider), Ipv6Mode.tunnel);
  });

  testWidgets('the stage says what the session holds while the tunnel is up', (
    tester,
  ) async {
    await preferences.setInt(mtuKey, 1400);
    container.dispose();
    await build();
    await pumpConnection(tester);

    expect(find.text(l10n.connectionStageDown), findsOneWidget);
    expect(
      find.widgetWithText(AppStageWell, '1400'),
      findsOneWidget,
      reason: 'with no session the stage shows what the next one takes',
    );

    channel.emitStatus(ConnectionStatus.connected);
    channel.emitStatistics(receivedBytes: 1, sentBytes: 1, interfaceMtu: 1380);
    await tester.pumpAndSettle();

    expect(find.text(l10n.connectionStageUp), findsOneWidget);
    expect(find.widgetWithText(AppStageWell, '1380'), findsOneWidget);
    expect(find.widgetWithText(AppStageWell, '1400'), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  });

  for (final (name, well, target) in [
    (
      'size',
      (AppLocalizations l10n) => l10n.connectionMtuHeader,
      find.byType(AppTextField),
    ),
    (
      'family',
      (AppLocalizations l10n) => l10n.connectionIpv6Title,
      find.byType(AppChoiceTiles<Ipv6Mode>),
    ),
  ]) {
    testWidgets('the $name on the stage leads to its group', (tester) async {
      await pumpConnection(tester);
      tester.view.physicalSize = const Size(420, 700);
      await tester.pumpAndSettle();
      final bottom = tester.view.physicalSize.height;
      expect(tester.getRect(target).top, greaterThan(bottom));

      await tester.tap(find.widgetWithText(AppStageWell, well(l10n)));
      await tester.pumpAndSettle();

      expect(tester.getRect(target).top, lessThan(bottom));
    });
  }

  group('networks named local by hand', () {
    Future<void> pumpBypassing(
      WidgetTester tester, {
      bool onDesktop = false,
    }) async {
      await preferences.setBool(localNetworkKey, true);
      container.dispose();
      await build(onDesktop: onDesktop);
      await pumpConnection(tester);
    }

    Future<void> add(
      WidgetTester tester,
      String text, {
      bool inTunnel = false,
    }) async {
      final hint = find.text(
        inTunnel
            ? l10n.connectionLocalTunnelHint
            : l10n.connectionLocalExtraHint,
      );
      await tester.enterText(
        find.ancestor(of: hint, matching: find.byType(AppTextField)),
        text,
      );
      await tester.pump();
      final tick = find.descendant(
        of: find.ancestor(of: hint, matching: find.byType(AppChipField)),
        matching: find.byTooltip(l10n.commonAdd),
      );
      await tester.ensureVisible(tick);
      await tester.tap(tick);
      await tester.pumpAndSettle();
    }

    List<String> inTunnel() =>
        container.read(activeTrafficPolicyProvider).localNetworksInTunnel;

    List<String> named() =>
        container.read(activeTrafficPolicyProvider).extraLocalNetworks;

    testWidgets('are not offered while the bypass is off', (tester) async {
      await pumpConnection(tester);

      expect(find.text(l10n.connectionLocalOwnTitle), findsNothing);
    });

    testWidgets('a network typed in is kept without its host bits', (
      tester,
    ) async {
      await pumpBypassing(tester);

      await add(tester, '100.64.5.7/24');

      expect(named(), ['100.64.5.0/24']);
      expect(find.text('100.64.5.0/24'), findsOneWidget);
    });

    testWidgets('a share of the internet is not a local network', (
      tester,
    ) async {
      await pumpBypassing(tester);

      await add(tester, '0.0.0.0/1');

      expect(find.text(l10n.connectionLocalExtraTooWide), findsOneWidget);
      expect(named(), isEmpty);
    });

    testWidgets(
      'an office subnet inside a private range goes through the VPN',
      (tester) async {
        await pumpBypassing(tester);

        await add(tester, '10.20.5.9/16', inTunnel: true);

        expect(inTunnel(), ['10.20.0.0/16']);
        expect(named(), isEmpty);
        expect(find.text('10.20.0.0/16'), findsOneWidget);
      },
    );

    testWidgets('a subnet outside every local network is not sent through it', (
      tester,
    ) async {
      await pumpBypassing(tester);

      await add(tester, '8.8.8.0/24', inTunnel: true);

      expect(find.text(l10n.connectionLocalTunnelNotLocal), findsOneWidget);
      expect(inTunnel(), isEmpty);
    });

    testWidgets('of networks pasted at once the refused one stays typed', (
      tester,
    ) async {
      await pumpBypassing(tester);

      await add(tester, '100.64.5.0/24, 192.168.7.0/24 198.18.0.0/15');

      expect(named(), ['100.64.5.0/24', '198.18.0.0/15']);
      expect(find.text('192.168.7.0/24'), findsOneWidget);
      expect(find.text(l10n.connectionLocalExtraCovered), findsOneWidget);
    });

    testWidgets('a range the bypass already takes is not named twice', (
      tester,
    ) async {
      await pumpBypassing(tester);

      await add(tester, '192.168.7.0/24');

      expect(find.text(l10n.connectionLocalExtraCovered), findsOneWidget);
      expect(named(), isEmpty);
    });

    testWidgets('networks added while the first is being stored all land', (
      tester,
    ) async {
      await pumpBypassing(tester);
      final storing = Completer<void>();
      trafficStore.writesHeldBy = storing.future;

      await add(tester, '100.64.0.0/16');
      await add(tester, '198.18.0.0/15');
      await add(tester, '100.64.5.0/24', inTunnel: true);
      expect(named(), isEmpty);
      storing.complete();
      await tester.pumpAndSettle();

      expect(named(), ['100.64.0.0/16', '198.18.0.0/15']);
      expect(inTunnel(), ['100.64.5.0/24']);
      expect(find.text(l10n.connectionLocalTunnelNotLocal), findsNothing);
    });

    testWidgets('a network the store refused stays typed', (tester) async {
      await pumpBypassing(tester);
      trafficStore.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      await add(tester, '100.64.5.0/24');

      expect(named(), isEmpty);
      expect(
        tester
            .widgetList<AppChipField>(find.byType(AppChipField))
            .first
            .controller
            .text,
        '100.64.5.0/24',
      );
    });

    testWidgets('a network removed is gone', (tester) async {
      await pumpBypassing(tester);
      await add(tester, '100.64.5.0/24');

      await tester.tap(find.byTooltip(l10n.commonDelete));
      await tester.pumpAndSettle();

      expect(named(), isEmpty);
    });

    testWidgets('a network removed comes back where it was', (tester) async {
      await pumpBypassing(tester);
      await add(tester, '100.64.5.0/24');
      await add(tester, '100.64.6.0/24');

      await tester.tap(find.byTooltip(l10n.commonDelete).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(named(), ['100.64.6.0/24']);
      expect(
        find.text('100.64.5.0/24'),
        findsOneWidget,
        reason: 'the toast names the network that went',
      );

      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(named(), ['100.64.5.0/24', '100.64.6.0/24']);
      await tester.pumpAndSettle();
    });

    testWidgets('only the connected subnets is kept for the next connection', (
      tester,
    ) async {
      await pumpBypassing(tester);

      final tile = find.widgetWithText(
        AppSwitchTile,
        l10n.connectionLocalConnectedOnlyTitle,
      );
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(
        container.read(activeTrafficPolicyProvider).localNetworksConnectedOnly,
        isTrue,
      );
    });

    testWidgets('a network behind a gateway is not offered on a phone', (
      tester,
    ) async {
      await pumpBypassing(tester);

      expect(find.text(l10n.connectionLocalRoutesTitle), findsNothing);
    });

    Future<void> route(
      WidgetTester tester,
      String network,
      String gateway,
    ) async {
      final hint = find.text(l10n.connectionLocalRoutesGatewayHint);
      final card = find
          .ancestor(of: hint, matching: find.byType(AppCard))
          .first;
      await tester.enterText(
        find.descendant(of: card, matching: find.byType(AppTextField)).first,
        network,
      );
      await tester.enterText(
        find.ancestor(of: hint, matching: find.byType(AppTextField)),
        gateway,
      );
      final add = find.descendant(
        of: card,
        matching: find.text(l10n.commonAdd),
      );
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
    }

    List<LocalNetworkRoute> routes() =>
        container.read(activeTrafficPolicyProvider).localNetworkRoutes;

    group('networks behind a gateway carried to a phone', () {
      const office = LocalNetworkRoute(
        network: '10.50.0.0/16',
        gateway: '192.168.10.1',
      );
      const lab = LocalNetworkRoute(
        network: '10.60.0.0/16',
        gateway: '192.168.10.1',
      );
      String named(LocalNetworkRoute route) =>
          l10n.connectionLocalRoutesEntry(route.network, route.gateway);

      Future<void> carry(
        WidgetTester tester,
        List<LocalNetworkRoute> carried,
      ) async {
        await container
            .read(trafficPolicyControllerProvider.notifier)
            .editLocalNetworkRoutes((_) => carried);
        await tester.pumpAndSettle();
      }

      testWidgets('are listed with nothing to add one or judge its gateway', (
        tester,
      ) async {
        await pumpBypassing(tester);
        await carry(tester, const [office]);
        container.read(unreachableGatewaysControllerProvider.notifier).report(
          const [office],
        );
        await tester.pumpAndSettle();

        expect(find.text(named(office)), findsOneWidget);
        expect(find.text(l10n.connectionLocalRoutesNoGateway), findsOneWidget);
        expect(find.text(l10n.connectionLocalRoutesGatewayHint), findsNothing);
        expect(find.text(l10n.connectionLocalRoutesUnreachable), findsNothing);
      });

      testWidgets('are not listed while the bypass is off', (tester) async {
        await pumpConnection(tester);
        await carry(tester, const [office]);

        expect(find.text(named(office)), findsNothing);
      });

      testWidgets('leave the list once sent through the VPN whole', (
        tester,
      ) async {
        await pumpBypassing(tester);
        await carry(tester, const [office, lab]);

        await add(tester, '10.50.0.0/16', inTunnel: true);

        expect(find.text(named(office)), findsNothing);
        expect(find.text(named(lab)), findsOneWidget);
      });

      testWidgets('are hidden with the addresses', (tester) async {
        await pumpBypassing(tester);
        await carry(tester, const [office]);

        final privacy = container.read(privacyControllerProvider.notifier);
        await privacy.setEnabled(enabled: true);
        await privacy.setCategory(PrivacyCategory.addresses, hidden: true);
        await tester.pumpAndSettle();

        expect(find.text(l10n.connectionLocalRoutesTitle), findsOneWidget);
        expect(find.textContaining('10.50.0.0/16'), findsNothing);
      });

      testWidgets('come back after the last one took the list with it', (
        tester,
      ) async {
        await pumpBypassing(tester);
        await carry(tester, const [office]);

        final delete = find.descendant(
          of: find.widgetWithText(AppListTile, named(office)),
          matching: find.byTooltip(l10n.commonDelete),
        );
        await tester.ensureVisible(delete);
        await tester.tap(delete);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(routes(), isEmpty);
        expect(find.text(l10n.connectionLocalRoutesTitle), findsNothing);

        await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(routes(), const [office]);
        expect(find.text(l10n.connectionLocalRoutesTitle), findsOneWidget);
        await tester.pumpAndSettle();
      });
    });

    testWidgets('a network behind a gateway is kept with it on the desktop', (
      tester,
    ) async {
      await pumpBypassing(tester, onDesktop: true);

      await route(tester, '10.50.3.4/16', '192.168.10.1');

      expect(routes(), const [
        LocalNetworkRoute(network: '10.50.0.0/16', gateway: '192.168.10.1'),
      ]);
      expect(
        find.text(
          l10n.connectionLocalRoutesEntry('10.50.0.0/16', '192.168.10.1'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a network behind a gateway being stored is not taken twice', (
      tester,
    ) async {
      await pumpBypassing(tester, onDesktop: true);
      final storing = Completer<void>();
      trafficStore.writesHeldBy = storing.future;

      await route(tester, '10.50.0.0/16', '192.168.10.1');
      await route(tester, '10.50.0.0/16', '192.168.10.2');
      storing.complete();
      await tester.pumpAndSettle();

      expect(routes(), const [
        LocalNetworkRoute(network: '10.50.0.0/16', gateway: '192.168.10.1'),
      ]);
      expect(find.text(l10n.connectionLocalRoutesDuplicate), findsOneWidget);
    });

    testWidgets('a network whose gateway no adapter holds says so', (
      tester,
    ) async {
      const unreachable = LocalNetworkRoute(
        network: '10.50.0.0/16',
        gateway: '192.168.10.1',
      );
      await pumpBypassing(tester, onDesktop: true);
      await route(tester, unreachable.network, unreachable.gateway);

      container.read(unreachableGatewaysControllerProvider.notifier).report(
        const [unreachable],
      );
      await tester.pumpAndSettle();

      expect(find.text(l10n.connectionLocalRoutesUnreachable), findsOneWidget);
    });

    testWidgets(
      'a link-local gateway is kept with the adapter named after it',
      (tester) async {
        await pumpBypassing(tester, onDesktop: true);

        await route(tester, 'fd42:20::/64', 'fe80::1%Ethernet 2');

        expect(routes(), const [
          LocalNetworkRoute(
            network: 'fd42:20::/64',
            gateway: 'fe80::1%Ethernet 2',
          ),
        ]);
      },
    );

    testWidgets('a link-local gateway laid nowhere without an adapter asks '
        'for one', (tester) async {
      const unplaced = LocalNetworkRoute(
        network: 'fd42:20::/64',
        gateway: 'fe80::1',
      );
      await pumpBypassing(tester, onDesktop: true);
      await route(tester, unplaced.network, unplaced.gateway);

      container.read(unreachableGatewaysControllerProvider.notifier).report(
        const [unplaced],
      );
      await tester.pumpAndSettle();

      expect(
        find.text(l10n.connectionLocalRoutesLinkLocalUnplaced),
        findsOneWidget,
      );
      expect(find.text(l10n.connectionLocalRoutesUnreachable), findsNothing);
    });

    testWidgets('local networks the system would not rebuild for are told '
        'while the session is up', (tester) async {
      await pumpBypassing(tester);

      channel.emitStatus(ConnectionStatus.connected, localNetworksBehind: true);
      await tester.pumpAndSettle();

      expect(find.text(l10n.connectionLocalNetworksBehind), findsOneWidget);

      channel.emitStatus(
        ConnectionStatus.disconnected,
        localNetworksBehind: true,
      );
      await tester.pumpAndSettle();

      expect(find.text(l10n.connectionLocalNetworksBehind), findsNothing);
    });

    testWidgets('local networks left behind are reconnected once however '
        'often the banner is pressed', (tester) async {
      await pumpBypassing(tester);
      channel.emitStatus(ConnectionStatus.connected, localNetworksBehind: true);
      await tester.pumpAndSettle();
      final reconnect = find.text(l10n.commonReconnect);
      await tester.ensureVisible(reconnect);

      await tester.tap(reconnect);
      await tester.pump();
      await tester.tap(reconnect, warnIfMissed: false);
      await tester.pump();

      expect(channel.stopCalls, 1);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('a network partly sent through the VPN names what got no '
        'route', (tester) async {
      await pumpBypassing(tester, onDesktop: true);
      await route(tester, '10.50.1.0/24', '192.168.10.1');
      await add(tester, '10.50.1.0/25', inTunnel: true);

      container.read(unreachableGatewaysControllerProvider.notifier).report(
        const [
          LocalNetworkRoute(network: '10.50.1.128/25', gateway: '192.168.10.1'),
        ],
      );
      await tester.pumpAndSettle();

      expect(
        find.text(l10n.connectionLocalRoutesUnreachablePart('10.50.1.128/25')),
        findsOneWidget,
      );

      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: true);
      await privacy.setCategory(PrivacyCategory.addresses, hidden: true);
      await tester.pumpAndSettle();

      expect(find.textContaining('10.50.1.128/25'), findsNothing);
      expect(
        find.text(
          l10n.connectionLocalRoutesUnreachablePart(
            '•' * '10.50.1.128/25'.length,
          ),
        ),
        findsOneWidget,
      );

      await privacy.setEnabled(enabled: false);
      container
          .read(unreachableGatewaysControllerProvider.notifier)
          .report(const []);
      await tester.pumpAndSettle();

      expect(
        find.text(l10n.connectionLocalRoutesUnreachablePart('10.50.1.128/25')),
        findsNothing,
      );
    });

    testWidgets('a bypass the disk refused under the strict mode puts the mode '
        'back and says so', (tester) async {
      container.dispose();
      await build(onDesktop: true);
      await container.read(trafficPolicyControllerProvider.future);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitch(KillSwitchMode.strict);
      await pumpConnection(tester);
      disk.refusing = true;

      await tester.tap(
        find.widgetWithText(AppSwitchTile, l10n.connectionLocalNetworkTitle),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, l10n.commonApply).last);
      await tester.pump();
      await tester.pump();

      expect(find.text(l10n.failureStorageWriteFailed), findsOneWidget);
      expect(
        container.read(activeTrafficPolicyProvider).killSwitch,
        KillSwitchMode.strict,
      );
      expect(container.read(localNetworkControllerProvider), isFalse);
      expect(preferences.getBool(localNetworkKey), isNot(isTrue));
      expect(find.text(l10n.connectionLocalOwnTitle), findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('a gateway inside its own network is refused', (tester) async {
      await pumpBypassing(tester, onDesktop: true);

      await route(tester, '10.50.0.0/16', '10.50.0.1');

      expect(
        find.text(l10n.connectionLocalRoutesGatewayInside),
        findsOneWidget,
      );
      expect(routes(), isEmpty);
    });

    testWidgets('a bypass the system lets through says nothing of it', (
      tester,
    ) async {
      await pumpBypassing(tester);

      expect(find.text(l10n.localNetworkBypassDenied), findsNothing);
    });

    testWidgets('a bypass without the permission says so and asks for it', (
      tester,
    ) async {
      system.localNetwork = false;
      system.answer = LocalNetworkAnswer.granted;
      await pumpBypassing(tester);

      expect(find.text(l10n.localNetworkBypassDenied), findsOneWidget);

      await tester.tap(
        find.widgetWithText(AppButton, l10n.localNetworkAccessGrant),
      );
      await tester.pumpAndSettle();

      expect(find.text(l10n.localNetworkBypassDenied), findsNothing);
    });

    testWidgets('a permission the system stopped asking about leads to '
        'settings', (tester) async {
      system.localNetwork = false;
      system.answer = LocalNetworkAnswer.blocked;
      await pumpBypassing(tester);

      await tester.tap(
        find.widgetWithText(AppButton, l10n.localNetworkAccessGrant),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(AppButton, l10n.networkNamesOpenSettings),
      );
      await tester.pumpAndSettle();

      expect(system.settingsOpened, 1);
    });
  });
  group('the subnet of the tunnel over the network underneath', () {
    Future<void> pumpOn(WidgetTester tester, String subnet) async {
      await preferences.setBool(localNetworkKey, true);
      container.dispose();
      await build(
        network: (
          fingerprint: NetworkFingerprint(
            transport: NetworkTransport.wifi,
            subnet: subnet,
          ),
          name: null,
          metered: false,
          routerMac: null,
        ),
      );
      await container.read(serversControllerProvider.future);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      await pumpConnection(tester);
    }

    testWidgets('is named with the guess it rests on', (tester) async {
      await pumpOn(tester, '10.8.1.0/24');

      expect(find.text(l10n.connectionSubnetClashTitle), findsOneWidget);
      expect(
        find.text(
          l10n.connectionSubnetClashGuessed(
            '10.8.1.0/24',
            '10.8.1.0/24',
            '10.8.1.0/24',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('says nothing of a network it does not meet', (tester) async {
      await pumpOn(tester, '192.168.1.0/24');

      expect(find.text(l10n.connectionSubnetClashTitle), findsNothing);
    });
  });
}
