import 'package:verqis_client/app/desktop/tray_panel.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/domain/connection/connection_fallback.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  Server? server;
  late int opened;
  late int quit;

  setUp(() async {
    channel = FakeTunnelChannel();
    server = null;
    opened = 0;
    quit = 0;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    // The connect button goes through the fallback chain, which reads settings.
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        activeServerProvider.overrideWith((ref) => server),
        secureStoreProvider.overrideWith((ref) async => InMemorySecureStore()),
        settingsProfilesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        listChecksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trafficPolicyStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trustedNetworksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        proxyProfileStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SizedBox.fromSize(
            size: TrayPanel.size,
            child: TrayPanel(onOpen: () => opened++, onQuit: () => quit++),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('an idle tunnel shows a stopped clock and no traffic', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('00:00:00'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('0 B/s'), findsNWidgets(2));
    expect(find.text('0 B'), findsNWidgets(2));
  });

  testWidgets('a session that broke is counted down to and given up on', (
    tester,
  ) async {
    await pump(tester);

    channel.emitStatus(
      ConnectionStatus.disconnected,
      killSwitch: KillSwitchState.blocking,
      retryLeft: const Duration(seconds: 45),
      retryWait: const Duration(minutes: 1),
      networkHeld: true,
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Reconnecting in 00:45'), findsOneWidget);

    await tester.tap(find.text('Open the network'));
    await tester.pump();
    expect(channel.stopCalls, 1);

    channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
    await tester.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Open the network'), findsNothing);
  });

  testWidgets('a pause is counted down and ended at the service', (
    tester,
  ) async {
    await pump(tester);

    channel.emitStatus(
      ConnectionStatus.disconnected,
      pauseLeft: const Duration(minutes: 15),
    );
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Paused · 14:5'), findsOneWidget);

    await tester.tap(find.text('Return now'));
    await tester.pump();
    expect(channel.pauseResumes, 1);
    expect(channel.startedWith, isEmpty);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('a session of another server is named instead of the chosen', (
    tester,
  ) async {
    container.read(connectionStateControllerProvider);
    await pump(tester);

    channel.emitStatus(
      ConnectionStatus.connected,
      session: const RunningSession(protocol: VpnProtocol.xray),
    );
    await tester.pumpAndSettle();

    expect(find.text('Another session is running:'), findsOneWidget);
    expect(find.text('XRay'), findsOneWidget);
    expect(find.text('No server selected'), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the streamer mode covers the name of the server', (
    tester,
  ) async {
    for (final (name, category) in const [
      ('198.51.100.7', PrivacyCategory.addresses),
      ('Home', PrivacyCategory.names),
    ]) {
      server = Server(
        id: name,
        name: name,
        hostName: '198.51.100.7',
        containers: [],
      );
      container.invalidate(activeServerProvider);
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: false);
      await pump(tester);
      expect(find.bySemanticsLabel(name), findsOneWidget);

      await privacy.setCategories({category});
      await privacy.setEnabled(enabled: true);
      await tester.pump();

      expect(find.text(name), findsNothing);
      expect(find.bySemanticsLabel(name), findsNothing);
    }
  });

  testWidgets('a live tunnel shows the session and what went through it', (
    tester,
  ) async {
    container.read(connectionStateControllerProvider);
    await pump(tester);

    // The panel listens before the service speaks, as in the running app.
    channel.emitStatus(
      ConnectionStatus.connected,
      connectedFor: const Duration(minutes: 2, seconds: 5),
    );
    channel.emitStatistics(receivedBytes: 4194304, sentBytes: 1048576);
    await tester.pumpAndSettle();

    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('00:02:05'), findsOneWidget);
    expect(find.text('4.0 MB'), findsOneWidget);
    expect(find.text('1.0 MB'), findsOneWidget);
    expect(find.text('Disconnect'), findsOneWidget);

    // The session clock is a timer, so the tunnel comes down before the test.
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  });

  testWidgets('the actions report back to the shell', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Open'));
    await tester.tap(find.text('Quit'));
    await tester.pump();

    expect(opened, 1);
    expect(quit, 1);
  });

  testWidgets('a panel opened from the keyboard is used from it', (
    tester,
  ) async {
    await pump(tester);

    Focus.of(tester.element(find.text('Open'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(opened, 1);
  });

  testWidgets('the toggle drives the tunnel', (tester) async {
    container.read(connectionStateControllerProvider);
    await pump(tester);

    await tester.tap(find.text('Connect'));
    // One frame reaches the fallback chain, the next reaches the tunnel.
    await tester.pump();
    await tester.pump();

    expect(
      container.read(connectionStateControllerProvider),
      ConnectionStatus.failed,
    );
  });

  testWidgets('a chain between two ways in is cancelled by the toggle', (
    tester,
  ) async {
    container.read(connectionStateControllerProvider);
    await pump(tester);
    final chain = container.read(connectionFallbackControllerProvider.notifier);

    for (final phase in [FallbackPhase.picking, FallbackPhase.waiting]) {
      chain.state = FallbackState(phase: phase);
      await tester.pump();
      expect(find.text('Connect'), findsNothing);
      expect(find.text('Connecting...'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump();

      expect(find.text('Connect'), findsOneWidget);
      expect(channel.startedWith, isEmpty);
    }
  });

  testWidgets('the panel holds together at 200% system font', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = TrayPanel.size;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: TrayPanel(onOpen: () {}, onQuit: () {}),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
