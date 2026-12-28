import 'package:verqis_client/shared/toast/app_toast.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/features/home/connect_button_face.dart';

import 'dart:io';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/version.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/ikev2_import.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/traffic/app_traffic.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/traffic/app_monitor_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/features/home/connect_button.dart';
import 'package:verqis_client/features/home/traffic_sparkline.dart';
import 'package:verqis_client/features/home/tunnel_silence_providers.dart';
import 'package:verqis_client/domain/settings/home_list_look.dart';
import 'package:verqis_client/features/servers/dense_dropdown_rows.dart';
import 'package:verqis_client/features/servers/dropdown_servers.dart';
import 'package:verqis_client/features/servers/home_list_look_providers.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/server_dropdown.dart';
import 'package:verqis_client/features/servers/server_list_row.dart';
import 'package:verqis_client/features/servers/server_list_tile.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/adaptive_scaffold.dart';
import 'package:verqis_client/shared/widgets/app_screen.dart';
import 'package:verqis_client/shared/widgets/wallpaper_backdrop.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/platform/television_system_channel.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late ProviderContainer container;
  late _QuietSource traffic;

  /// Fixed so every machine runs the same suite.
  late bool desktop;
  late bool routesNames;
  late bool television;
  late bool estimatesBypass;

  /// Stands in for the silence window, which takes wall-clock time.
  late bool unanswered;

  /// By host, the rest stay silent.
  late Map<String, Duration> pings;

  Future<void> build() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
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
        onDesktopHostProvider.overrideWithValue(desktop),
        nameRoutingProvider.overrideWithValue(routesNames),
        bypassEstimateSupportedProvider.overrideWithValue(estimatesBypass),
        hostResolverProvider.overrideWithValue(
          (host) async => const <String>[],
        ),
        if (television)
          systemChannelProvider.overrideWithValue(
            const TelevisionSystemChannel(),
          ),
        if (unanswered) unansweredSessionProvider.overrideWith(_Unanswered.new),
        probeRunnerProvider.overrideWithValue(
          (target, {until}) async => switch (target) {
            HandshakeTarget(:final host) when pings.containsKey(host) =>
              ProbeAnswered(pings[host]!),
            _ => const ProbeSilence(),
          },
        ),
        appTrafficSourceProvider.overrideWithValue(traffic),
        installedAppsProvider.overrideWith(
          (ref) async => const <InstalledApp>[],
        ),
      ],
    );
    await container.read(deviceTraitsControllerProvider.notifier).load();
  }

  setUp(() async {
    // A cached read of the country tables belongs to the test that made it.
    rootBundle.clear();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    traffic = _QuietSource();
    desktop = true;
    routesNames = true;
    television = false;
    estimatesBypass = false;
    unanswered = false;
    pings = const {};
    await build();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(720, 900),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pump();
  }

  Future<void> addServers(WidgetTester tester) async {
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(
      decodeServer(
        id: 'a',
        json: amneziaServerJson(name: 'Berlin'),
      ),
    );
    await servers.add(
      decodeServer(
        id: 'b',
        json: amneziaServerJson(name: 'Amsterdam'),
      ),
    );
    await servers.activate('a');
    await tester.pump();
  }

  Future<void> openPicker(WidgetTester tester) async {
    await tester.tap(find.byType(ServerDropdown));
    await tester.pumpAndSettle();
  }

  /// The open list covers the dropdown with its barrier, which closes on a tap.
  Future<void> closePicker(WidgetTester tester) async {
    await tester.tapAt(tester.getCenter(find.byType(ServerDropdown)));
    await tester.pumpAndSettle();
  }

  Finder rowOf(String id) => find.byWidgetPredicate(
    (widget) => widget is ServerListTile && widget.server.id == id,
  );

  /// One frame carries the status in, the next starts the fold, a timed one ends
  /// it.
  Future<void> raiseTunnel(WidgetTester tester) async {
    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('autoconnect raises the tunnel once the app is up', (
    tester,
  ) async {
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(
      decodeServer(
        id: 'a',
        json: amneziaServerJson(name: 'Berlin'),
      ),
    );
    await container
        .read(autoConnectControllerProvider.notifier)
        .set(enabled: true);

    await pumpApp(tester);
    channel.emitStatus(ConnectionStatus.disconnected);
    // Not pumpAndSettle: connecting animates for as long as it lasts.
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(channel.startedWith, hasLength(1));

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('autoconnect leaves alone a tunnel the service already holds', (
    tester,
  ) async {
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(
      decodeServer(
        id: 'a',
        json: amneziaServerJson(name: 'Berlin'),
      ),
    );
    await container
        .read(autoConnectControllerProvider.notifier)
        .set(enabled: true);

    await pumpApp(tester);
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(channel.startedWith, isEmpty);

    channel.emitStatus(ConnectionStatus.connected);
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(channel.startedWith, isEmpty);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('without the setting nothing connects on its own', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(channel.startedWith, isEmpty);
  });

  testWidgets('traffic appears with the connection and not before', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    expect(find.byType(TrafficSparkline), findsNothing);

    await raiseTunnel(tester);

    expect(find.byType(TrafficSparkline), findsOneWidget);

    // A tunnel left up keeps the session clock ticking past the test.
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('during a pause the ring brings the paused session back', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);
    channel.emitStatus(
      ConnectionStatus.disconnected,
      pauseLeft: const Duration(minutes: 5),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byType(ConnectButton));
    await tester.pump();

    expect(channel.pauseResumes, 1);
    expect(channel.startedWith, isEmpty);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the ring says connected once the routes are in', (tester) async {
    await pumpApp(tester);
    await addServers(tester);

    channel.emitStatus(ConnectionStatus.connected, settling: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Connecting...'), findsOneWidget);
    expect(find.text('Connected'), findsNothing);

    await raiseTunnel(tester);
    expect(find.text('Connected'), findsOneWidget);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the traffic block opens the traffic by application', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);
    await raiseTunnel(tester);

    await tester.tap(find.byType(TrafficSparkline));
    await tester.pumpAndSettle();

    expect(find.text('Traffic by application'), findsWidgets);
    final readsInSight = traffic.reads;
    expect(readsInSight, greaterThan(0));

    // The settings branch keeps the monitor mounted behind the home tab.
    container.read(routerProvider).go(AppRoutes.home);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(hours: 2));

    expect(traffic.reads, readsInSight);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpWidget(const SizedBox());
    // In the body: the binding looks for the monitor's timer before tear-down.
    container.dispose();
  });

  testWidgets('an IKEv2 server says what does not act, and counts nothing', (
    tester,
  ) async {
    await pumpApp(tester);
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(
      decodeServer(
        id: 'office',
        json: ikev2ServerJson({
          'hostName': '203.0.113.5',
          'auth': 'psk',
          'psk': 'shared',
          'local_id': 'phone',
        }, name: 'Office'),
      ),
    );
    await servers.activate('office');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      find.textContaining('Under IKEv2 all traffic goes through the server'),
      findsOneWidget,
    );

    await raiseTunnel(tester);

    expect(find.byType(TrafficSparkline), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('a session that only sends is not called one without traffic', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    await raiseTunnel(tester);
    expect(find.text('No traffic'), findsOneWidget);

    channel.emitStatistics(receivedBytes: 0, sentBytes: 12 * 1024);
    await tester.pump();

    expect(find.text('No traffic'), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the traffic graph is told by the bars it keeps', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester);
    await addServers(tester);
    await raiseTunnel(tester);
    final history = container.read(trafficHistoryControllerProvider.notifier)
      ..record(8 * 1024 * 1024, moved: true);
    for (var second = 0; second < TrafficHistoryController.capacity; second++) {
      history.record(second.isEven ? 1024 : 3072, moved: true);
    }
    await tester.pump();

    expect(
      tester.getSemantics(find.byType(TrafficSparkline)).label,
      contains('Average 2.0 KB/s, maximum 3.0 KB/s'),
    );

    semantics.dispose();
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the second pair of counters follows the classifier', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    await raiseTunnel(tester);
    channel.emitStatistics(
      receivedBytes: 4096,
      sentBytes: 2048,
      bypassReceivedBytes: 512,
      bypassSentBytes: 256,
    );
    await tester.pump();

    expect(find.textContaining('This session'), findsOneWidget);
    expect(find.textContaining('Past the tunnel'), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('a Windows estimate of what went past the tunnel says so', (
    tester,
  ) async {
    estimatesBypass = true;
    container.dispose();
    await build();
    await pumpApp(tester);
    await addServers(tester);

    await raiseTunnel(tester);
    channel.emitStatistics(
      receivedBytes: 4096,
      sentBytes: 2048,
      bypassReceivedBytes: 512,
      bypassSentBytes: 256,
    );
    await tester.pump();

    expect(find.textContaining('Past the tunnel ≈'), findsOneWidget);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('with the classifier up it shows what went past the tunnel', (
    tester,
  ) async {
    desktop = false;
    container.dispose();
    await build();
    await pumpApp(tester);
    await addServers(tester);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .addRule(
          const TrafficRule(
            kind: RuleKind.zone,
            value: 'ru',
            direction: RuleDirection.tunnel,
          ),
        );
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setRulesEnabled(enabled: true);
    await tester.pump();

    await raiseTunnel(tester);
    channel.emitStatistics(
      receivedBytes: 4096,
      sentBytes: 2048,
      bypassReceivedBytes: 512,
      bypassSentBytes: 256,
    );
    await tester.pump();

    expect(find.textContaining('Past the tunnel'), findsOneWidget);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('a chosen wallpaper stands behind the main screen', (
    tester,
  ) async {
    Finder picture() => find.descendant(
      of: find.byType(WallpaperBackdrop),
      matching: find.byType(Image),
    );
    // Chosen before the app is up: the real clock would run the app's timers.
    await tester.runAsync(
      () => container
          .read(wallpaperControllerProvider.notifier)
          .use(File('assets/flags/ad.png').readAsBytesSync()),
    );
    await pumpApp(tester);

    expect(picture(), findsOneWidget);
  });

  testWidgets('the narrow layout offers no way back from the home screen', (
    tester,
  ) async {
    await pumpApp(tester);

    expect(find.byIcon(AppIcons.backOf(TextDirection.ltr)), findsNothing);
  });

  /// Announced from the filters the service reports, not from the mode.
  testWidgets('a blocking kill switch is announced while the tunnel is down', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    expect(find.textContaining('Kill switch'), findsNothing);

    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setKillSwitch(KillSwitchMode.strict);
    await tester.pumpAndSettle();

    expect(
      find.text('Traffic is blocked while the tunnel is down'),
      findsNothing,
      reason: 'the mode is what was asked for, not what is in place',
    );

    channel.emitStatus(
      ConnectionStatus.disconnected,
      killSwitch: KillSwitchState.blocking,
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Traffic is blocked while the tunnel is down'),
      findsOneWidget,
    );
  });

  group('a session that broke', () {
    Future<void> breakSession(
      WidgetTester tester, {
      Duration? retryLeft,
      bool networkHeld = true,
      KillSwitchState killSwitch = KillSwitchState.blocking,
    }) async {
      channel
        ..emitStatus(ConnectionStatus.connected)
        ..emitFailure(const TunnelFailure(TunnelFailureReason.engineStopped))
        ..emitStatus(
          ConnectionStatus.disconnected,
          killSwitch: killSwitch,
          retryLeft: retryLeft,
          retryWait: retryLeft == null ? null : const Duration(minutes: 1),
          networkHeld: networkHeld,
        );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('counts down to the next try and is raised by a press', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(tester);

      await breakSession(tester, retryLeft: const Duration(seconds: 45));

      expect(find.text('Reconnecting...'), findsOneWidget);
      expect(find.text('00:45'), findsOneWidget);
      expect(find.text('Connection failed'), findsNothing);

      await tester.tap(find.byType(ConnectButtonFace));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(channel.startedWith, hasLength(1));
      channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('that waits with a start raises it anew by a press', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(tester);
      channel.emitStatus(
        ConnectionStatus.connecting,
        stage: ConnectingStage.waitingForNetwork,
        retryLeft: const Duration(seconds: 20),
        retryWait: const Duration(seconds: 30),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Waiting for network...'), findsNothing);
      expect(find.text('00:20'), findsOneWidget);

      await tester.tap(find.byType(ConnectButtonFace));
      await tester.pump();
      channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(channel.startedWith, hasLength(1));
      channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('leaves the network to be opened by hand', (tester) async {
      await pumpApp(tester);
      await addServers(tester);

      await breakSession(tester);

      expect(find.text('Connection failed'), findsOneWidget);
      await tester.tap(find.text('Open the network'));
      await tester.pump();

      expect(channel.stopCalls, 1);
      expect(channel.interimStops, 0);

      channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
      await tester.pumpAndSettle();

      expect(find.text('Disconnected'), findsOneWidget);
      expect(find.text('Open the network'), findsNothing);
    });

    testWidgets('only has its next try called off where no stop opens the '
        'network', (tester) async {
      await pumpApp(tester);
      await addServers(tester);

      await breakSession(
        tester,
        retryLeft: const Duration(seconds: 45),
        networkHeld: false,
      );

      expect(find.text('Open the network'), findsNothing);
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await tester.pump();
      expect(channel.stopCalls, 1);

      channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
      await tester.pumpAndSettle();
      expect(find.text('Disconnected'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
    });
  });

  group('the row of what is on', () {
    testWidgets('stays away until the appearance setting asks for it', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(tester);

      expect(find.byTooltip('Kill switch: Off'), findsNothing);

      await container
          .read(homeFeaturesShownControllerProvider.notifier)
          .set(shown: true);
      await tester.pumpAndSettle();

      expect(find.byTooltip('Kill switch: Off'), findsOneWidget);
    });

    testWidgets('lights a feature once it is on, in the same place', (
      tester,
    ) async {
      await container
          .read(homeFeaturesShownControllerProvider.notifier)
          .set(shown: true);
      await pumpApp(tester);
      await addServers(tester);
      final place = tester.getCenter(find.byTooltip('Kill switch: Off'));

      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitch(KillSwitchMode.strict);
      await tester.pumpAndSettle();

      expect(find.byTooltip('Kill switch: Off'), findsNothing);
      expect(tester.getCenter(find.byTooltip('Kill switch: On')), place);
    });

    testWidgets('off the desktop the kill switch is the system lockdown', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      await container
          .read(homeFeaturesShownControllerProvider.notifier)
          .set(shown: true);
      await pumpApp(tester);
      await addServers(tester);

      container
          .read(systemAlwaysOnControllerProvider.notifier)
          .report(alwaysOn: true, lockdown: true);
      await tester.pumpAndSettle();

      expect(find.byTooltip('Kill switch: On'), findsOneWidget);
    });

    testWidgets('a press opens the setting of the feature', (tester) async {
      await container
          .read(homeFeaturesShownControllerProvider.notifier)
          .set(shown: true);
      await pumpApp(tester);
      await addServers(tester);

      await tester.tap(find.byTooltip('Split tunneling: Off'));
      await tester.pumpAndSettle();

      expect(
        container.read(routerProvider).state.uri.path,
        AppRoutes.splitTunneling,
      );
    });
  });

  group('a network with no way out', () {
    testWidgets('is named as the reason the server never answered', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(tester);

      channel.emitStatus(
        ConnectionStatus.connecting,
        network: NetworkReachability.unvalidated,
      );
      await tester.pump(const Duration(seconds: 5));
      channel.emitFailure(
        const TunnelFailure(TunnelFailureReason.handshakeTimeout),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('No internet access'), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(ConnectActions),
          matching: find.text('No internet access'),
        ),
        findsNothing,
        reason: 'the ring names the network, and the reason does not repeat it',
      );
      expect(find.text('No answer from the server'), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('names a sign-in page while the tunnel is still trying', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(tester);

      channel.emitStatus(
        ConnectionStatus.connecting,
        network: NetworkReachability.portal,
      );
      await tester.pump();

      expect(
        find.text('The network asks you to sign in through a browser'),
        findsNothing,
        reason: 'a network that has only just changed is not news yet',
      );

      await tester.pump(const Duration(seconds: 5));

      expect(
        find.text('The network asks you to sign in through a browser'),
        findsOneWidget,
      );

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('leaves the server blamed where the network answers', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(tester);

      channel.emitStatus(
        ConnectionStatus.connecting,
        network: NetworkReachability.validated,
      );
      await tester.pump();
      channel.emitFailure(
        const TunnelFailure(TunnelFailureReason.handshakeTimeout),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('No answer from the server'), findsWidgets);
      expect(find.text('No internet access'), findsNothing);
    });

    testWidgets('is named over a session that hears nothing back', (
      tester,
    ) async {
      container.dispose();
      unanswered = true;
      await build();
      await pumpApp(tester);
      await addServers(tester);
      await raiseTunnel(tester);

      expect(find.text('No answer from the server'), findsWidgets);

      channel.emitStatus(
        ConnectionStatus.connected,
        network: NetworkReachability.unvalidated,
      );
      await tester.pump();

      expect(
        find.text('No answer from the server'),
        findsNothing,
        reason: 'the network is the cause even before it is named',
      );

      await tester.pump(const Duration(seconds: 5));

      expect(find.text('No internet access'), findsWidgets);
      expect(find.text('No answer from the server'), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });
  });

  group('a withdrawn version', () {
    testWidgets('is named under the ring and leads to the release', (
      tester,
    ) async {
      await container
          .read(sharedPreferencesProvider)
          .setString('update.retracted', '$appRelease security');
      await pumpApp(tester);
      await addServers(tester);

      final line = find.text('This version is withdrawn · Update');
      expect(line, findsOneWidget);
      await tester.tap(line);
      await tester.pumpAndSettle();

      expect(container.read(routerProvider).state.uri.path, AppRoutes.about);
    });

    testWidgets('says nothing of a release withdrawn before this one', (
      tester,
    ) async {
      await container
          .read(sharedPreferencesProvider)
          .setString('update.retracted', '2020.1.1 security');
      await pumpApp(tester);
      await addServers(tester);

      expect(find.textContaining('withdrawn'), findsNothing);
    });
  });

  testWidgets('a server answering in scraps is named under the ring', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);
    await raiseTunnel(tester);

    channel.emitStatus(ConnectionStatus.connected, starved: true);
    await tester.pump();
    expect(find.text('The server answers intermittently'), findsOneWidget);

    // The desktop service reconnects it while it says so.
    channel.emitStatus(ConnectionStatus.connecting, starved: true);
    await tester.pump();
    expect(find.text('The server answers intermittently'), findsOneWidget);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    expect(find.text('The server answers intermittently'), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the session total appears with the connection', (tester) async {
    await pumpApp(tester);
    await addServers(tester);

    // The counters subscribe when they appear, so the sample comes after them.
    await raiseTunnel(tester);
    channel.emitStatistics(receivedBytes: 2048, sentBytes: 1024);
    await tester.pump();

    expect(find.textContaining('This session'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the button gives back its air once the tunnel is up', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    final idle = tester.getTopLeft(find.byType(ConnectButton)).dy;

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(tester.getTopLeft(find.byType(ConnectButton)).dy, lessThan(idle));

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the button slides up rather than jumping', (tester) async {
    await pumpApp(tester);
    await addServers(tester);

    final idle = tester.getTopLeft(find.byType(ConnectButton)).dy;

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final midway = tester.getTopLeft(find.byType(ConnectButton)).dy;

    await tester.pump(const Duration(milliseconds: 500));
    final raised = tester.getTopLeft(find.byType(ConnectButton)).dy;

    expect(raised, lessThan(idle));
    expect(midway, lessThan(idle));
    expect(midway, greaterThan(raised), reason: 'still on its way up');

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the raised button follows the position of its own', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    final offset = container.read(
      connectedButtonOffsetControllerProvider.notifier,
    );

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final middle = tester.getCenter(find.byType(ConnectButton)).dy;

    await offset.select(ConnectButtonOffsetController.minimum);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getCenter(find.byType(ConnectButton)).dy, lessThan(middle));

    await offset.select(ConnectButtonOffsetController.maximum);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      tester.getCenter(find.byType(ConnectButton)).dy,
      greaterThan(middle),
    );

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the gap above the navigation bar ignores the gesture area', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    await pumpApp(tester, size: const Size(500, 900));
    await addServers(tester);

    expect(
      find.byIcon(AppIcons.iconHome),
      findsOneWidget,
      reason: 'a server marked with the house symbol would be measured instead',
    );
    final navigation = tester.getRect(
      find
          .ancestor(
            of: find.byIcon(AppIcons.iconHome),
            matching: find.byType(SizedBox),
          )
          .first,
    );
    final picker = tester.getRect(find.byType(ServerDropdown));

    expect(navigation.top - picker.bottom, 16);
  });

  testWidgets('the narrow layout keeps the server picker within thumb reach', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    final picker = tester.getRect(find.byType(ServerDropdown));
    expect(picker.center.dy, greaterThan(900 / 2));
  });

  testWidgets('the wide layout keeps the server picker at the foot', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1200, 900));
    await addServers(tester);

    final picker = tester.getRect(find.byType(ServerDropdown));
    expect(picker.center.dy, greaterThan(900 / 2));
  });

  group('a server kept out of the picker', () {
    testWidgets('is not offered while another one is in use', (tester) async {
      await pumpApp(tester);
      await addServers(tester);
      await container
          .read(serversControllerProvider.notifier)
          .setHidden('b', hidden: true);
      await tester.pumpAndSettle();

      await openPicker(tester);

      expect(rowOf('a'), findsOneWidget);
      expect(rowOf('b'), findsNothing);
    });

    testWidgets('is still offered while it is the one in use', (tester) async {
      await pumpApp(tester);
      await addServers(tester);
      await container
          .read(serversControllerProvider.notifier)
          .setHidden('a', hidden: true);
      await tester.pumpAndSettle();

      await openPicker(tester);

      expect(rowOf('a'), findsOneWidget);
    });
  });

  group('the skins of the picker', () {
    /// Berlin in «Work», Amsterdam outside every folder, Oslo in «Home».
    /// Returns the id of «Work».
    Future<String> addFolders(WidgetTester tester) async {
      await addServers(tester);
      final servers = container.read(serversControllerProvider.notifier);
      await servers.add(
        decodeServer(
          id: 'c',
          json: amneziaServerJson(name: 'Oslo'),
        ),
      );
      await servers.activate('a');
      final work = await servers.groupServers('Work', ['a']);
      await servers.groupServers('Home', ['c']);
      await tester.pumpAndSettle();
      return switch (work) {
        Success(:final value) => value,
        Failure(:final failure) => fail('$failure'),
      };
    }

    Future<void> wear(
      WidgetTester tester,
      HomeListSkin skin, {
      HomeListFolders folders = HomeListFolders.active,
    }) async {
      final look = container.read(homeListLookControllerProvider.notifier);
      await look.setSkin(skin);
      await look.setFolders(folders);
      await tester.pump();
    }

    Finder denseRowOf(String id) => find.byWidgetPredicate(
      (widget) => widget is DenseServerTile && widget.server.id == id,
    );

    testWidgets('the dense skin opens every folder when asked', (tester) async {
      await pumpApp(tester);
      await addFolders(tester);
      await wear(tester, HomeListSkin.dense, folders: HomeListFolders.all);

      await openPicker(tester);

      expect(denseRowOf('a'), findsOneWidget);
      expect(denseRowOf('b'), findsOneWidget);
      expect(denseRowOf('c'), findsOneWidget);
      expect(find.byType(DenseGroupHeading), findsNWidgets(2));
      expect(find.byType(ServerListTile), findsNothing);
    });

    testWidgets('a folder left open comes back when the list remembers it', (
      tester,
    ) async {
      await pumpApp(tester);
      await addFolders(tester);
      await wear(
        tester,
        HomeListSkin.classic,
        folders: HomeListFolders.remembered,
      );

      await openPicker(tester);
      expect(rowOf('c'), findsNothing);
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(rowOf('c'), findsOneWidget);
      await closePicker(tester);
      expect(rowOf('c'), findsNothing);
      await openPicker(tester);

      expect(rowOf('c'), findsOneWidget);
    });

    testWidgets('the rail opens on the folder of the server in use', (
      tester,
    ) async {
      await pumpApp(tester);
      await addFolders(tester);
      await wear(tester, HomeListSkin.rail);

      await openPicker(tester);
      expect(rowOf('a'), findsOneWidget);
      expect(rowOf('c'), findsNothing);
      await tester.tap(find.byTooltip('All'));
      await tester.pumpAndSettle();

      expect(rowOf('b'), findsOneWidget);
      expect(rowOf('c'), findsOneWidget);
    });

    testWidgets('the rail covers the name of a group with the lists', (
      tester,
    ) async {
      await pumpApp(tester);
      await addFolders(tester);
      await wear(tester, HomeListSkin.rail);
      await openPicker(tester);
      expect(find.byTooltip('Home'), findsWidgets);
      final named = find.byTooltip('Work').evaluate().length;
      expect(named, 1);

      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setCategory(PrivacyCategory.groupNames, hidden: true);
      await privacy.setEnabled(enabled: true);
      await tester.pumpAndSettle();

      expect(find.byTooltip('Work'), findsNothing);
    });

    testWidgets('the rail finds a server by its name', (tester) async {
      await pumpApp(tester);
      await addFolders(tester);
      await wear(tester, HomeListSkin.railDense);

      await openPicker(tester);
      await tester.tap(find.byTooltip('Search by name or address'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'osl');
      await tester.pumpAndSettle();

      expect(denseRowOf('c'), findsOneWidget);
      expect(denseRowOf('a'), findsNothing);
    });

    testWidgets('the rail offers favourites once one is starred', (
      tester,
    ) async {
      await pumpApp(tester);
      final work = await addFolders(tester);
      await wear(tester, HomeListSkin.rail);

      await openPicker(tester);
      expect(find.byTooltip('Favorites'), findsNothing);
      await closePicker(tester);
      await container
          .read(serversControllerProvider.notifier)
          .setPinned(work, 'a', pinned: true);
      await tester.pumpAndSettle();
      await openPicker(tester);

      expect(find.byTooltip('Favorites'), findsOneWidget);
    });

    Finder blurUnder() => find.descendant(
      of: find.byType(DropdownGround),
      matching: find.byType(BackdropFilter),
    );

    testWidgets('the glass blurs what lies behind the list', (tester) async {
      await pumpApp(tester);
      await addServers(tester);
      await container
          .read(homeListLookControllerProvider.notifier)
          .setBacking(HomeListBacking.glass);

      await openPicker(tester);

      expect(blurUnder(), findsOneWidget);
    });

    testWidgets('a television gets the glass without the blur', (tester) async {
      container.dispose();
      television = true;
      await build();
      await pumpApp(tester);
      await addServers(tester);
      await container
          .read(homeListLookControllerProvider.notifier)
          .setBacking(HomeListBacking.glass);

      await openPicker(tester);

      expect(find.byType(DropdownGround), findsOneWidget);
      expect(blurUnder(), findsNothing);
    });

    testWidgets('the server list skin draws the rows of the server list', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(tester);
      await wear(tester, HomeListSkin.serverList);

      await openPicker(tester);

      expect(find.byType(ServerListRow), findsNWidgets(2));
      expect(find.byType(ServerListTile), findsNothing);
    });
  });

  testWidgets('a cancelled attempt draws no traffic on its way down', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    channel.emitStatus(ConnectionStatus.connecting);
    await tester.pump();
    await container
        .read(connectionStateControllerProvider.notifier)
        .disconnect();
    await tester.pump();

    expect(
      container.read(connectionStateControllerProvider),
      ConnectionStatus.disconnecting,
      reason: 'the state the chart used to appear in',
    );
    expect(find.byType(TrafficSparkline), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the connect button follows the position setting', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    final offset = container.read(
      connectButtonOffsetControllerProvider.notifier,
    );
    final middle = tester.getCenter(find.byType(ConnectButton)).dy;

    await offset.select(ConnectButtonOffsetController.minimum);
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byType(ConnectButton)).dy, lessThan(middle));

    await offset.select(ConnectButtonOffsetController.maximum);
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.byType(ConnectButton)).dy,
      greaterThan(middle),
    );
  });

  testWidgets('the landscape layout keeps the picker at the foot', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(800, 400));
    await addServers(tester);

    final picker = tester.getRect(find.byType(ServerDropdown));

    expect(
      picker.left,
      greaterThan(tester.getRect(find.byType(ConnectButton)).right),
      reason: 'the half the ring does not take',
    );
    expect(400 - picker.bottom, lessThan(16), reason: 'against the foot');
  });

  testWidgets('the rail keeps its room beside a cutout', (tester) async {
    const double cutout = 88;
    tester.view.padding = const FakeViewPadding(left: cutout);
    tester.view.viewPadding = const FakeViewPadding(left: cutout);
    await pumpApp(tester, size: const Size(800, 400));
    await addServers(tester);

    final icon = tester.getRect(find.byIcon(AppIcons.iconHome).first);
    final beside = tester.getRect(find.byType(AppScreen)).left;

    expect(
      beside - cutout,
      closeTo(AdaptiveScaffold.railWidth, 1),
      reason: 'the inset was taken out of the rail instead of added to it',
    );
    expect(icon.left, greaterThan(cutout), reason: 'the icon is in the cutout');
    expect(icon.right, lessThan(beside), reason: 'the icon is on the screen');
  });

  testWidgets('the landscape layout stands the ring beside its report', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(800, 400));
    await addServers(tester);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      tester.getCenter(find.byType(ConnectButton)).dx,
      lessThan(tester.getCenter(find.byType(TrafficSparkline)).dx),
    );

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets(
    'a window twice as wide as tall stands the ring beside the picker',
    (tester) async {
      await pumpApp(tester, size: const Size(3440, 1440));
      await addServers(tester);

      expect(
        tester.getRect(find.byType(ServerDropdown)).left,
        greaterThan(tester.getRect(find.byType(ConnectButton)).right),
      );
    },
  );

  testWidgets('a wide window of the usual shape keeps the upright column', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1920, 1080));
    await addServers(tester);

    expect(
      tester.getRect(find.byType(ServerDropdown)).top,
      greaterThan(tester.getRect(find.byType(ConnectButton)).bottom),
    );
  });

  testWidgets('the wide layout names the application once', (tester) async {
    await pumpApp(tester, size: const Size(1200, 900));
    await addServers(tester);

    expect(find.text('Verqis'), findsOneWidget);
  });

  group('a session the service runs for a server not held here', () {
    const office = RunningSession(
      serverId: 'z',
      name: 'Office',
      protocol: VpnProtocol.xray,
    );

    testWidgets('is named under the picker, and its own session is not', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(tester);

      channel.emitStatus(ConnectionStatus.connected, session: office);
      await tester.pump();

      expect(find.text('Another session is running:'), findsOneWidget);
      expect(find.text('Office'), findsOneWidget);
      expect(find.text('XRay'), findsOneWidget);
      expect(find.text('Berlin'), findsOneWidget);

      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'a'),
      );
      await tester.pump();

      expect(find.text('Another session is running:'), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('an address for a name is covered with the addresses', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(tester);
      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);

      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(
          name: 'vpn.example',
          protocol: VpnProtocol.xray,
          nameIsAddress: true,
        ),
      );
      await tester.pump();

      expect(find.text('Another session is running:'), findsOneWidget);
      expect(find.text('vpn.example'), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('keeps its name covered with the names', (tester) async {
      await pumpApp(tester);
      await addServers(tester);
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: true);
      await privacy.setCategory(PrivacyCategory.names, hidden: true);

      channel.emitStatus(ConnectionStatus.connected, session: office);
      await tester.pump();

      expect(find.text('Another session is running:'), findsOneWidget);
      expect(find.text('Office'), findsNothing);
      expect(find.text('XRay'), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });
  });

  testWidgets('a session of a server held here becomes the chosen one', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    channel.emitStatus(
      ConnectionStatus.connected,
      session: const RunningSession(serverId: 'b', name: 'Amsterdam'),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Amsterdam'), findsOneWidget);
    expect(find.text('Berlin'), findsNothing);
    expect(find.text('Another session is running:'), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the dropdown lists the servers and switches the active one', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);

    expect(find.text('Amsterdam'), findsNothing);

    await tester.tap(find.byType(ServerDropdown));
    await tester.pumpAndSettle();
    expect(find.text('Amsterdam'), findsOneWidget);

    await tester.tap(find.text('Amsterdam'));
    await tester.pumpAndSettle();

    expect(container.read(activeServerProvider)?.name, 'Amsterdam');
    expect(find.text('Berlin'), findsNothing);
  });

  testWidgets('the streamer mode covers the address under the picker alone', (
    tester,
  ) async {
    await pumpApp(tester);
    await addServers(tester);
    Finder inPicker(Finder finder) =>
        find.descendant(of: find.byType(ServerDropdown), matching: finder);

    expect(inPicker(find.text('203.0.113.10')), findsOneWidget);

    await container
        .read(privacyControllerProvider.notifier)
        .setEnabled(enabled: true);
    await tester.pump();

    expect(inPicker(find.text('203.0.113.10')), findsNothing);
    expect(inPicker(find.textContaining('AmneziaWG')), findsOneWidget);
  });

  group('the protocol above the picker', () {
    testWidgets('is not offered for a server with one way in', (tester) async {
      await pumpApp(tester);
      await addServers(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('Protocol:'), findsNothing);
    });

    testWidgets('changes what the server connects with', (tester) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: twoContainerServerJson()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Protocol: AmneziaWG'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VLESS · TCP · REALITY'));
      await tester.pumpAndSettle();

      expect(
        container.read(activeServerProvider)?.defaultContainerName,
        'amnezia-xray',
      );
      expect(find.textContaining('Protocol: VLESS'), findsOneWidget);
      expect(channel.startedWith, isEmpty, reason: 'nothing was up to move');
    });

    group('while a fallback rides another', () {
      Future<void> ride(WidgetTester tester) async {
        await pumpApp(tester);
        await container
            .read(serversControllerProvider.notifier)
            .add(decodeServer(id: 'a', json: twoContainerServerJson()));
        channel
          ..reconfigureAnswer = true
          ..emitStatus(
            ConnectionStatus.connected,
            session: const RunningSession(
              serverId: 'a',
              container: 'amnezia-xray',
            ),
          );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      Future<void> pick(WidgetTester tester, Finder choice) async {
        await tester.tap(find.textContaining('Protocol: VLESS'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(choice);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      testWidgets('names it, and the chosen one brings the session back', (
        tester,
      ) async {
        await ride(tester);
        expect(find.textContaining('AmneziaWG'), findsNothing);

        await pick(tester, find.textContaining('AmneziaWG'));

        expect(
          channel.reconfiguredWith.last[ConfigKeys.sessionContainer],
          'amnezia-awg',
        );

        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
        await tester.pump();
        expect(find.text('Protocol: AmneziaWG'), findsOneWidget);
      });

      testWidgets('it can be made the chosen one where it runs', (
        tester,
      ) async {
        await ride(tester);

        await pick(tester, find.text('VLESS · TCP · REALITY'));

        expect(
          container.read(activeServerProvider)?.defaultContainerName,
          'amnezia-xray',
        );

        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
      });
    });
  });

  group('the dropdown reaches a server past its fold', () {
    Future<void> openWithTen(WidgetTester tester) async {
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      for (var index = 0; index < 10; index++) {
        await servers.add(
          decodeServer(
            id: 's$index',
            json: amneziaServerJson(name: 'Server $index'),
          ),
        );
      }
      await servers.activate('s0');
      await tester.pump();
      await openPicker(tester);
      expect(find.text('Server 9').hitTestable(), findsNothing);
    }

    testWidgets('by a finger', (tester) async {
      await openWithTen(tester);

      await tester.drag(
        find.byType(ServerListTile).first,
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();

      expect(find.text('Server 9').hitTestable(), findsOneWidget);
    });

    testWidgets('by the mouse wheel', (tester) async {
      await openWithTen(tester);

      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(
        mouse.hover(tester.getCenter(find.byType(ServerListTile).first)),
      );
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 600)));
      await tester.pumpAndSettle();

      expect(find.text('Server 9').hitTestable(), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('and shows that there is more', (tester) async {
      await openWithTen(tester);

      expect(
        find.ancestor(
          of: find.byType(ServerListTile).first,
          matching: find.byType(Scrollbar),
        ),
        findsOneWidget,
      );
      expect(
        find.byType(ServerListTile).hitTestable().evaluate().length,
        greaterThanOrEqualTo(5),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  testWidgets('the dropdown sorts by ping until it closes', (tester) async {
    pings = const {
      '203.0.113.1': Duration(milliseconds: 90),
      '203.0.113.2': Duration(milliseconds: 20),
    };
    await pumpApp(tester);
    final servers = container.read(serversControllerProvider.notifier);
    for (final (id, name) in [('1', 'Berlin'), ('2', 'Amsterdam')]) {
      await servers.add(
        decodeServer(
          id: id,
          json: amneziaServerJson(name: name, host: '203.0.113.$id'),
        ),
      );
    }
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
    List<String> shown() => [
      for (final row in tester.widgetList<ServerListTile>(
        find.byType(ServerListTile),
      ))
        row.server.name,
    ];

    await openPicker(tester);
    expect(shown(), ['Berlin', 'Amsterdam']);

    await tester.tap(find.byTooltip('By ping until the list closes'));
    await tester.pumpAndSettle();
    expect(shown(), ['Amsterdam', 'Berlin']);

    await closePicker(tester);
    await openPicker(tester);
    expect(shown(), ['Berlin', 'Amsterdam']);
    await closePicker(tester);
  });

  testWidgets('the dropdown opens the group of the server in use alone', (
    tester,
  ) async {
    await pumpApp(tester);
    final servers = container.read(serversControllerProvider.notifier);
    for (final (id, name) in [('a', 'Berlin'), ('b', 'Paris'), ('c', 'Oslo')]) {
      await servers.add(
        decodeServer(
          id: id,
          json: amneziaServerJson(name: name),
        ),
      );
    }
    await servers.createGroup('Europe', serverId: 'a');
    await servers.createGroup('North', serverId: 'c');
    await servers.activate('a');
    await tester.pump();

    await openPicker(tester);

    expect(rowOf('a'), findsOneWidget);
    expect(rowOf('c'), findsNothing);

    await tester.tap(find.text('North'));
    await tester.pumpAndSettle();
    expect(rowOf('c'), findsOneWidget);

    await tester.tap(rowOf('c'));
    await tester.pumpAndSettle();
    expect(container.read(activeServerProvider)?.id, 'c');
  });

  testWidgets('the dropdown splits an open subscription by region chips', (
    tester,
  ) async {
    await pumpApp(tester);
    final servers = container.read(serversControllerProvider.notifier);
    await servers.settleSubscription(
      const ServerGroup(
        id: 'sub',
        name: 'Provider',
        source: SubscriptionSource(url: 'https://panel.example/sub'),
      ),
      [
        for (final (id, name) in [
          ('de', '🇩🇪 Berlin'),
          ('fr', '🇫🇷 Paris'),
          ('jp', '🇯🇵 Tokyo'),
        ])
          decodeServer(
            id: id,
            json: amneziaServerJson(name: name),
          ),
      ],
    );
    await servers.activate('de');
    await tester.pump();

    await openPicker(tester);
    expect(find.text('Europe • 2'), findsOneWidget);
    expect(rowOf('jp'), findsOneWidget);

    await tester.tap(find.text('Asia • 1'));
    await tester.pumpAndSettle();

    expect(rowOf('de'), findsNothing);
    expect(rowOf('jp'), findsOneWidget);
  });

  testWidgets('a subscription about to end is named under the picker', (
    tester,
  ) async {
    await pumpApp(tester);
    final servers = container.read(serversControllerProvider.notifier);
    final node = decodeServer(
      id: 'n',
      json: amneziaServerJson(name: 'Node'),
    );
    Future<void> subscribe(DateTime expire) => servers.settleSubscription(
      ServerGroup(
        id: 'sub',
        name: 'Provider',
        source: SubscriptionSource(
          url: 'https://panel.example/sub',
          arrival: SubscriptionArrival(
            usage: SubscriptionUsage(expire: expire),
          ),
        ),
      ),
      [node],
    );

    await subscribe(DateTime.now().add(const Duration(days: 10)));
    await servers.activate('n');
    await tester.pump();
    expect(find.textContaining('Provider'), findsNothing);

    await subscribe(DateTime.now().add(const Duration(days: 1)));
    await tester.pump();
    expect(find.textContaining('“Provider” ends'), findsOneWidget);

    await subscribe(DateTime.now().subtract(const Duration(days: 1)));
    await tester.pump();
    expect(find.textContaining('“Provider” ended'), findsOneWidget);
  });

  group('a remote control', () {
    bool focusedWithin(Finder finder) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      final targets = finder.evaluate().toSet();
      if (targets.contains(focused)) return true;
      var within = false;
      focused.visitAncestorElements((ancestor) {
        within = targets.contains(ancestor);
        return !within;
      });
      return within;
    }

    Future<void> pressUntil(
      WidgetTester tester,
      LogicalKeyboardKey key,
      Finder finder,
    ) async {
      for (var press = 0; press < 12; press++) {
        if (focusedWithin(finder)) return;
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
      expect(focusedWithin(finder), isTrue, reason: 'never reached by $key');
    }

    setUp(() async {
      container.dispose();
      television = true;
      await build();
    });

    testWidgets('starts on the ring, and its button raises the tunnel', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(960, 540));
      await addServers(tester);

      expect(focusedWithin(find.byType(ConnectButton)), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();

      expect(channel.startedWith, hasLength(1));

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('keeps the ring focused through a tunnel coming down', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(960, 540));
      await addServers(tester);
      await raiseTunnel(tester);

      await container
          .read(connectionStateControllerProvider.notifier)
          .disconnect();
      await tester.pump();
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();

      expect(focusedWithin(find.byType(ConnectButton)), isTrue);
    });

    testWidgets('switches the server from the picker', (tester) async {
      await pumpApp(tester, size: const Size(960, 540));
      await addServers(tester);

      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowDown,
        find.byType(ServerDropdown),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      // The list opens upwards from the foot of the screen.
      await pressUntil(tester, LogicalKeyboardKey.arrowUp, rowOf('b'));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(container.read(activeServerProvider)?.name, 'Amsterdam');
    });

    testWidgets('reaches a toast from the top of the screen and comes back', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(960, 540));
      await addServers(tester);
      final toasts = container.read(toastQueueProvider.notifier);
      var undone = 0;

      toasts.info('Copied');
      await tester.pump(const Duration(milliseconds: 300));
      for (var press = 0; press < 6; press++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
      }
      expect(
        focusedWithin(find.byType(AppToast)),
        isFalse,
        reason: 'it offers nothing to press',
      );

      toasts.undoable('Deleted', undoLabel: 'Undo', onUndo: () => undone++);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      for (var press = 0; press < 6; press++) {
        if (focusedWithin(find.byType(AppToast))) break;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
      }
      expect(focusedWithin(find.byType(AppToast)), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(focusedWithin(find.byType(AppToast)), isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(focusedWithin(find.byType(AppToast)), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(undone, 1);
      expect(focusedWithin(find.byType(AppToast)), isFalse);
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    });

    testWidgets('reaches the settings through the panel', (tester) async {
      await pumpApp(tester, size: const Size(960, 540));
      await addServers(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(focusedWithin(find.byType(ConnectButton)), isFalse);
      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowDown,
        find.ancestor(
          of: find.byIcon(AppIcons.settings),
          matching: find.byType(InkWell),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(find.byType(AppScreen), findsOneWidget);
      // The screen's search field is the first stop.
      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowRight,
        find.byType(AppScreen),
      );
    });

    testWidgets('leaves the ring alone off a television', (tester) async {
      container.dispose();
      television = false;
      await build();
      await pumpApp(tester);
      await addServers(tester);

      expect(focusedWithin(find.byType(ConnectButton)), isFalse);

      await pressUntil(
        tester,
        LogicalKeyboardKey.tab,
        find.byType(ConnectButton),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(channel.startedWith, hasLength(1));

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });
  });
}

final class _QuietSource implements AppTrafficSource {
  int reads = 0;

  @override
  Duration get period => const Duration(hours: 1);

  @override
  Future<bool> needsAccess() async => false;

  @override
  Future<bool> requestAccess() async => false;

  @override
  Future<AppTrafficReading> read() async {
    reads++;
    return AppTrafficReading(since: DateTime(2026, 10, 23), counts: const []);
  }
}

class _Unanswered extends UnansweredSession {
  @override
  bool build() => true;
}
