import 'dart:async';
import 'dart:typed_data';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/network/trusted_networks_repository.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/networks/network_servers_push.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_empty_state.dart';
import 'package:verqis_client/shared/widgets/app_hint.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/storage/held_store.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const NetworkFingerprint _home = NetworkFingerprint(
  transport: NetworkTransport.wifi,
  subnet: '192.168.1.0/24',
  gateway: '192.168.1.1',
);

const NetworkFingerprint _cafe = NetworkFingerprint(
  transport: NetworkTransport.wifi,
  subnet: '10.20.30.0/24',
  gateway: '10.20.30.1',
);

final class _FakeSystemChannel extends SystemChannelDefaults {
  ObservedNetwork? network = (
    fingerprint: _home,
    name: null,
    metered: false,
    routerMac: null,
  );

  bool names = false;
  bool supported = true;
  NetworkNamesAnswer answer = NetworkNamesAnswer.refused;
  int asked = 0;
  int settingsOpened = 0;

  bool exempt = true;
  int exemptionsAsked = 0;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<ObservedNetwork?> currentNetwork() async => network;

  @override
  Future<bool> networkNamesSupported() async => supported;

  @override
  Future<bool> networkNamesGranted() async => names;

  @override
  Future<NetworkNamesAnswer> requestNetworkNames() async {
    asked++;
    names = answer == NetworkNamesAnswer.granted;
    return answer;
  }

  @override
  Future<bool> openAppSettings() async {
    settingsOpened++;
    return true;
  }

  @override
  Future<bool> batteryExempt() async => exempt;

  @override
  Future<bool> requestBatteryExemption() async {
    exemptionsAsked++;
    return true;
  }
}

void main() {
  late FakeTunnelChannel channel;
  late HeldStore networkStore;
  late _FakeSystemChannel system;
  late ProviderContainer container;

  Future<void> build({bool rulesInService = false}) async {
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
        ...TestStores(trustedNetworks: networkStore).overrides,
        systemChannelProvider.overrideWithValue(system),
        // The rule is Android's, and the widget tree runs on neither platform.
        trustedNetworksSupportedProvider.overrideWithValue(true),
        // The Android half, where the application decides and the config carries it.
        networkRulesInServiceProvider.overrideWithValue(rulesInService),
      ],
    );
  }

  setUp(() async {
    channel = FakeTunnelChannel();
    networkStore = HeldStore(InMemorySecureStore(), holds: StoreOperation.load);
    system = _FakeSystemChannel();
    await build();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  /// [settle] is off while a tunnel comes up: the connecting dots never settle.
  Future<void> pumpApp(WidgetTester tester, {bool settle = true}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String location) async {
    container.read(routerProvider).go(location);
    await tester.pumpAndSettle();
  }

  List<TrustedNetwork> networks() =>
      container.read(trustedNetworksControllerProvider).value ?? const [];

  Future<void> trustCurrent(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(AppButton, 'Trust this network'));
    await tester.pumpAndSettle();
  }

  /// Frames only, a settle would run out the toast's timer.
  Future<void> undo(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.bySemanticsLabel('Undo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('the current network is what an entry is made from', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);

    expect(find.text('192.168.1.0/24 · 192.168.1.1'), findsWidgets);
    await trustCurrent(tester);

    expect(networks().single.fingerprint, _home);
    expect(find.widgetWithText(AppButton, 'Stop trusting'), findsOneWidget);
  });

  testWidgets('the stage says what the current network means now', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);
    expect(find.text('This network is not trusted'), findsOneWidget);

    await trustCurrent(tester);
    expect(find.text('This network is trusted'), findsOneWidget);

    container
        .read(trustedNetworkHoldControllerProvider.notifier)
        .report(down: true);
    await tester.pumpAndSettle();
    expect(find.text('Trusted network, the tunnel is down'), findsOneWidget);
  });

  testWidgets('nothing trusted is a quiet line, not a placeholder', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);

    expect(
      find.widgetWithText(AppHint, 'Nothing is trusted yet'),
      findsOneWidget,
    );
    expect(find.byType(AppEmptyState), findsNothing);
  });

  testWidgets('a name arriving keeps the entry it names', (tester) async {
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);

    system.answer = NetworkNamesAnswer.granted;
    system.network = (
      fingerprint: _home,
      name: 'FRITZ!Box',
      metered: false,
      routerMac: null,
    );
    await go(tester, AppRoutes.networkNames);
    await tester.tap(find.widgetWithText(AppButton, 'Allow names'));
    await tester.pumpAndSettle();

    expect(system.asked, 1);
    expect(networks(), hasLength(1));
    expect(networks().single.fingerprint, _home);
    expect(networks().single.name, 'FRITZ!Box');
  });

  testWidgets('a refused permission changes nothing but says so', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);

    await go(tester, AppRoutes.networkNames);
    // Pumped, since settling runs the clock past the toast.
    await tester.tap(find.widgetWithText(AppButton, 'Allow names'));
    await tester.pump();
    await tester.pump();

    expect(networks().single.name, isNull);
    expect(find.textContaining('The permission was not given'), findsOneWidget);
  });

  /// The pair the framework turns into `onShow`.
  Future<void> returnFromSystem(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
  }

  /// After a second refusal the system answers without a dialog.
  testWidgets(
    'a permission the system stopped asking about leads to settings',
    (tester) async {
      system.answer = NetworkNamesAnswer.nearbyDevicesBlocked;
      await pumpApp(tester);
      await go(tester, AppRoutes.trustedNetworks);
      await trustCurrent(tester);

      await go(tester, AppRoutes.networkNames);
      await tester.tap(find.widgetWithText(AppButton, 'Allow names'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppButton, 'Allow names'), findsNothing);
      expect(find.textContaining('«Nearby devices»'), findsOneWidget);

      await tester.tap(find.widgetWithText(AppButton, 'Open app settings'));
      await tester.pumpAndSettle();
      expect(system.settingsOpened, 1);

      system.names = true;
      system.network = (
        fingerprint: _home,
        name: 'FRITZ!Box',
        metered: false,
        routerMac: null,
      );
      await returnFromSystem(tester);

      expect(find.text('Names are on'), findsOneWidget);
      expect(networks().single.name, 'FRITZ!Box');
    },
  );

  testWidgets('the location switch is named below Android 13', (tester) async {
    system.answer = NetworkNamesAnswer.locationBlocked;
    await pumpApp(tester);
    await go(tester, AppRoutes.networkNames);
    await tester.tap(find.widgetWithText(AppButton, 'Allow names'));
    await tester.pumpAndSettle();

    expect(find.textContaining('«Location»'), findsOneWidget);
  });

  testWidgets('on Android 13 and later names are not offered', (tester) async {
    system.supported = false;
    // The nearby permission can still be held, but it carries no name.
    system.names = true;
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);

    expect(find.text('Names are on'), findsNothing);
    expect(find.text('Networks are shown by subnet'), findsWidgets);

    await go(tester, AppRoutes.networkNames);
    expect(find.textContaining('reveals a Wi-Fi name only'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Allow names'), findsNothing);
    expect(find.text('Names are on'), findsNothing);
  });

  group('running in the background', () {
    testWidgets('is asked about once a network is trusted, and not before', (
      tester,
    ) async {
      system.exempt = false;
      await pumpApp(tester);
      await go(tester, AppRoutes.trustedNetworks);

      expect(find.text('The system may stop Verqis'), findsNothing);

      await trustCurrent(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Allow background work'));
      await tester.pumpAndSettle();

      expect(system.exemptionsAsked, 1);
    });

    testWidgets('is not asked about once the system agreed', (tester) async {
      system.exempt = false;
      await pumpApp(tester);
      await go(tester, AppRoutes.trustedNetworks);
      await trustCurrent(tester);
      expect(find.text('The system may stop Verqis'), findsOneWidget);

      system.exempt = true;
      await returnFromSystem(tester);

      expect(find.text('The system may stop Verqis'), findsNothing);
    });
  });

  testWidgets('a caption outranks the name and an empty one drops it', (
    tester,
  ) async {
    system.network = (
      fingerprint: _home,
      name: 'FRITZ!Box',
      metered: false,
      routerMac: null,
    );
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);

    await tester.tap(find.text('FRITZ!Box').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Home');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(AppButton, 'Apply'));
    await tester.pumpAndSettle();

    expect(networks().single.label, 'Home');
    expect(networks().single.name, 'FRITZ!Box');

    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '   ');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(AppButton, 'Apply'));
    await tester.pumpAndSettle();

    expect(networks().single.label, isNull);
    expect(networks().single.name, 'FRITZ!Box');
  });

  testWidgets('the rules reach the config the next tunnel is raised with', (
    tester,
  ) async {
    await pumpApp(tester);
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: 'a',
            json: amneziaServerJson(name: 'Berlin'),
          ),
        );
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);

    final config = switch (container.read(activeTunnelConfigProvider)) {
      Success(:final value) => value,
      _ => fail('expected a config'),
    };
    expect(config['trustedNetworks'], [
      {
        'transport': 'wifi',
        'subnet': '192.168.1.0/24',
        'gateway': '192.168.1.1',
      },
    ]);
  });

  testWidgets('a server chosen for a kind of network rides in the config', (
    tester,
  ) async {
    await pumpApp(tester);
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
        json: amneziaServerJson(name: 'Tallinn'),
      ),
    );
    await servers.activate('a');
    await container
        .read(networkServersControllerProvider.notifier)
        .choose(NetworkTransport.cellular, serverId: 'b');
    await tester.pumpAndSettle();

    final config = switch (container.read(activeTunnelConfigProvider)) {
      Success(:final value) => value,
      _ => fail('expected a config'),
    };
    final entry =
        (config[ConfigKeys.networkServers]! as List).single
            as Map<String, Object?>;
    expect(entry['transport'], 'cellular');
    expect(entry, isNot(contains('network')));
    expect(
      (entry['config']! as Map<String, Object?>)[ConfigKeys.sessionServerId],
      'b',
    );
  });

  testWidgets('two kinds of network given one server share its config', (
    tester,
  ) async {
    await pumpApp(tester);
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
        json: amneziaServerJson(name: 'Tallinn'),
      ),
    );
    await servers.activate('a');
    final rules = container.read(networkServersControllerProvider.notifier);
    await rules.choose(NetworkTransport.cellular, serverId: 'b');
    await rules.choose(NetworkTransport.wifi, serverId: 'b');
    await tester.pumpAndSettle();

    final config = switch (container.read(activeTunnelConfigProvider)) {
      Success(:final value) => value,
      _ => fail('expected a config'),
    };
    final entries = [
      for (final entry in config[ConfigKeys.networkServers]! as List)
        entry as Map<String, Object?>,
    ];
    expect(entries.map((entry) => entry['transport']), hasLength(2));
    expect(identical(entries.first['config'], entries.last['config']), isTrue);
  });

  /// The entries the active server's config carries for the networks.
  List<Map<String, Object?>> ridden() => [
    for (final entry
        in switch (container.read(activeTunnelConfigProvider)) {
              Success(:final value) => value,
              _ => fail('expected a config'),
            }[ConfigKeys.networkServers]!
            as List)
      entry as Map<String, Object?>,
  ];

  Object? containerRidden(Map<String, Object?> entry) =>
      (entry['config']! as Map<String, Object?>)[ConfigKeys.sessionContainer];

  testWidgets('a protocol named for a network rides in the config, and one '
      'removed since gives way to the server\'s own', (tester) async {
    await pumpApp(tester);
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(decodeServer(id: 'a', json: twoContainerServerJson()));
    final rules = container.read(networkServersControllerProvider.notifier);
    await rules.choose(
      NetworkTransport.cellular,
      serverId: 'a',
      container: 'amnezia-xray',
    );
    await rules.choose(NetworkTransport.wifi, serverId: 'a');
    await tester.pumpAndSettle();

    final [onRoad, atHome] = ridden();
    expect(onRoad['container'], 'amnezia-xray');
    expect(containerRidden(onRoad), 'amnezia-xray');
    expect(atHome, isNot(contains('container')));
    expect(containerRidden(atHome), 'amnezia-awg');

    await servers.replace(decodeServer(id: 'a', json: amneziaServerJson()));
    await tester.pumpAndSettle();

    expect(ridden().first, isNot(contains('container')));
    expect(containerRidden(ridden().first), 'amnezia-awg');
  });

  testWidgets('a server with several protocols asks for one after the server', (
    tester,
  ) async {
    await pumpApp(tester);
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(
      decodeServer(
        id: 'a',
        json: twoContainerServerJson(name: 'Tallinn'),
      ),
    );
    await servers.add(
      decodeServer(
        id: 'b',
        json: amneziaServerJson(name: 'Berlin'),
      ),
    );
    await go(tester, AppRoutes.trustedNetworks);
    NetworkServerRule? stored() =>
        container.read(networkServersControllerProvider).value?.singleOrNull;
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Mobile network'));
    await tap(find.text('Berlin'));
    expect((stored()?.serverId, stored()?.container), ('b', null));

    await tap(find.text('Mobile network'));
    await tap(find.text('Tallinn'));
    expect(find.text('As the server has it'), findsOneWidget);
    expect(stored()?.serverId, 'b');
    await tap(find.textContaining('VLESS').last);
    expect((stored()?.serverId, stored()?.container), ('a', 'amnezia-xray'));
    expect(find.textContaining('Tallinn · '), findsOneWidget);

    await tap(find.text('Mobile network'));
    await tap(find.text('Tallinn').last);
    await tap(find.text('As the server has it'));
    expect((stored()?.serverId, stored()?.container), ('a', null));
  });

  testWidgets('a rule changed under a live session reaches it at once', (
    tester,
  ) async {
    await pumpApp(tester);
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
        json: amneziaServerJson(name: 'Tallinn'),
      ),
    );
    await servers.activate('a');
    container.read(networkServersPushProvider);
    channel.emitStatus(ConnectionStatus.connected);
    await tester.pumpAndSettle();
    expect(channel.networkServersSent.single, isEmpty);

    await container
        .read(networkServersControllerProvider.notifier)
        .choose(NetworkTransport.cellular, serverId: 'b');
    await tester.pumpAndSettle();

    final sent = channel.networkServersSent.last.single! as Map;
    expect(sent['transport'], 'cellular');
    expect(channel.networkServersSent, hasLength(2));

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  });

  testWidgets('a network no longer trusted reaches the tunnel it holds down', (
    tester,
  ) async {
    await pumpApp(tester);
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(
      decodeServer(
        id: 'a',
        json: amneziaServerJson(name: 'Berlin'),
      ),
    );
    await servers.activate('a');
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);
    channel.reconfigureAnswer = true;
    channel.emitStatus(
      ConnectionStatus.disconnected,
      downInTrustedNetwork: true,
    );
    await tester.pumpAndSettle();
    final before = channel.reconfiguredWith.length;

    await tester.tap(find.widgetWithText(AppButton, 'Stop trusting'));
    await tester.pumpAndSettle();

    expect(channel.reconfiguredWith, hasLength(before + 1));
    expect(channel.reconfiguredWith.last[ConfigKeys.trustedNetworks], isNull);
    expect(container.read(runningTunnelConfigProvider), isNull);
  });

  testWidgets('a rule changed back while the change is unanswered reaches '
      'the session last', (tester) async {
    await pumpApp(tester);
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
        json: amneziaServerJson(name: 'Tallinn'),
      ),
    );
    await servers.activate('a');
    container.read(networkServersPushProvider);
    channel.emitStatus(ConnectionStatus.connected);
    await tester.pumpAndSettle();
    final held = channel.networkServersHeld = Completer<void>();
    final rules = container.read(networkServersControllerProvider.notifier);

    await rules.choose(NetworkTransport.cellular, serverId: 'b');
    await tester.pump();
    await rules.choose(NetworkTransport.cellular, serverId: null);
    await tester.pump();
    held.complete();
    await tester.pumpAndSettle();

    expect(channel.networkServersSent, hasLength(3));
    expect(channel.networkServersSent.last, isEmpty);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  });

  group('a rule changed while the session is not connected', () {
    Future<void> twoServers(WidgetTester tester) async {
      await pumpApp(tester);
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
          json: amneziaServerJson(name: 'Tallinn'),
        ),
      );
      await servers.activate('a');
      container.read(networkServersPushProvider);
    }

    Future<void> chooseCellular(WidgetTester tester, String? serverId) async {
      await container
          .read(networkServersControllerProvider.notifier)
          .choose(NetworkTransport.cellular, serverId: serverId);
      await tester.pump();
    }

    String? sentTransport() => switch (channel.networkServersSent.lastOrNull) {
      [final Map<Object?, Object?> entry] => entry['transport'] as String?,
      _ => null,
    };

    testWidgets('reaches a start held for a network', (tester) async {
      await twoServers(tester);
      channel.emitStatus(
        ConnectionStatus.connecting,
        stage: ConnectingStage.waitingForNetwork,
      );
      await tester.pump();

      await chooseCellular(tester, 'b');

      expect(sentTransport(), 'cellular');

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('reaches the session once it is up after its start', (
      tester,
    ) async {
      await twoServers(tester);
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connecting);
      await tester.pump();
      await chooseCellular(tester, 'b');
      expect(channel.networkServersSent, isEmpty);

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pumpAndSettle();

      expect(sentTransport(), 'cellular');

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('is not handed again to a session started with it', (
      tester,
    ) async {
      await twoServers(tester);
      await chooseCellular(tester, 'b');
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connecting);
      await tester.pump();
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pumpAndSettle();
      channel.emitStatus(
        ConnectionStatus.connecting,
        stage: ConnectingStage.reconnecting,
      );
      await tester.pump();
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pumpAndSettle();

      expect(channel.startedWith, hasLength(1));
      expect(channel.networkServersSent, isEmpty);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('reaches a reconnecting session, emptied as well', (
      tester,
    ) async {
      await twoServers(tester);
      await chooseCellular(tester, 'b');
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pumpAndSettle();
      channel.emitStatus(
        ConnectionStatus.connecting,
        stage: ConnectingStage.reconnecting,
      );
      await tester.pump();

      await chooseCellular(tester, null);

      expect(channel.networkServersSent.last, isEmpty);
      expect(channel.networkServersSent, hasLength(2));

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pumpAndSettle();
      expect(channel.networkServersSent, hasLength(2));

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('the server of a network can be handed back', (tester) async {
    await pumpApp(tester);
    final controller = container.read(
      networkServersControllerProvider.notifier,
    );
    await controller.choose(NetworkTransport.wifi, serverId: 'b');

    await controller.choose(NetworkTransport.wifi);

    expect(container.read(networkServersControllerProvider).value, isEmpty);
  });

  testWidgets('pressing the button holds the network rules', (tester) async {
    await pumpApp(tester);

    await container
        .read(connectionFallbackControllerProvider.notifier)
        .toggle();

    expect(channel.networkRulesHeld, 1);
  });

  testWidgets('a namesake with another router is not the trusted network', (
    tester,
  ) async {
    const router = 'a4:2b:b0:11:22:33';
    ObservedNetwork behind(String? mac) =>
        (fingerprint: _home, name: null, metered: false, routerMac: mac);
    system.network = behind('a4:2b:b0:44:55:66');
    await pumpApp(tester);
    final controller = container.read(
      trustedNetworksControllerProvider.notifier,
    );
    await controller.trust(behind(router));
    await go(tester, AppRoutes.trustedNetworks);

    expect(
      find.text('Same addresses as a trusted network, but another router'),
      findsOneWidget,
    );

    await controller.trust(behind('a4:2b:b0:44:55:66'));
    expect(
      container.read(trustedNetworksControllerProvider).value,
      hasLength(2),
    );
  });

  testWidgets(
    'a router the service could not name is none of the trusted ones',
    (tester) async {
      container.dispose();
      await build(rulesInService: true);
      await pumpApp(tester);
      final controller = container.read(
        trustedNetworksControllerProvider.notifier,
      );
      final service = container.read(serviceNetworkControllerProvider.notifier);
      ObservedNetwork behind(String? mac) =>
          (fingerprint: _home, name: null, metered: false, routerMac: mac);
      await controller.trust(behind('a4:2b:b0:11:22:33'));
      await controller.trust(behind('a4:2b:b0:44:55:66'));
      service.report(behind(null));
      await go(tester, AppRoutes.trustedNetworks);

      expect(find.text('This network is not trusted'), findsOneWidget);
      expect(find.widgetWithText(AppButton, 'Stop trusting'), findsNothing);
      expect(
        find.text(
          'Same addresses as a trusted network, but its router was not recognised',
        ),
        findsOneWidget,
      );

      service.report(behind('A4:2B:B0:44:55:66'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppButton, 'Stop trusting'), findsOneWidget);

      await controller.trust(behind(null));
      service.report(behind(null));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(AppButton, 'Stop trusting'),
        findsOneWidget,
        reason: 'an entry bound to no router covers every one',
      );
    },
  );

  testWidgets('a bound entry holds where no router can be read', (
    tester,
  ) async {
    system.network = (
      fingerprint: _home,
      name: null,
      metered: false,
      routerMac: null,
    );
    await pumpApp(tester);
    await container.read(trustedNetworksControllerProvider.notifier).trust((
      fingerprint: _home,
      name: null,
      metered: false,
      routerMac: 'a4:2b:b0:11:22:33',
    ));
    await go(tester, AppRoutes.trustedNetworks);

    expect(find.widgetWithText(AppButton, 'Stop trusting'), findsOneWidget);
  });

  testWidgets('an entry without a router is bound to the one in sight', (
    tester,
  ) async {
    const router = 'a4:2b:b0:11:22:33';
    system.network = (
      fingerprint: _home,
      name: null,
      metered: false,
      routerMac: router,
    );
    await pumpApp(tester);
    await container.read(trustedNetworksControllerProvider.notifier).trust((
      fingerprint: _home,
      name: null,
      metered: false,
      routerMac: null,
    ));
    await go(tester, AppRoutes.trustedNetworks);

    await tester.tap(find.text('Bind to this router'));
    await tester.pumpAndSettle();

    expect(
      container.read(trustedNetworksControllerProvider).value?.single.routerMac,
      router,
    );
    expect(find.text('Bind to this router'), findsNothing);
  });

  testWidgets('a device on no network has nothing to add and says so', (
    tester,
  ) async {
    system.network = null;
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);

    expect(find.text('No network'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Trust this network'), findsNothing);
  });

  testWidgets('the always-on VPN of the system contradicts a rule out loud', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);

    expect(find.text('The system keeps the VPN up'), findsNothing);

    container
        .read(systemAlwaysOnControllerProvider.notifier)
        .report(alwaysOn: true, lockdown: null);
    await tester.pumpAndSettle();

    expect(find.text('The system keeps the VPN up'), findsOneWidget);
  });

  group('what the automatic connection does about them', () {
    /// Frames only, the connecting dots never settle.
    Future<void> letItStart(WidgetTester tester) async {
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    /// The pair the framework turns into `onShow`.
    Future<void> comeBack(WidgetTester tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await letItStart(tester);
    }

    /// Before the tree: the automatic connection acts once, in `initState`.
    Future<void> arm() async {
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'Berlin'),
            ),
          );
      await container
          .read(autoConnectControllerProvider.notifier)
          .set(enabled: true);
      await container.read(trustedNetworksControllerProvider.notifier).trust((
        fingerprint: _home,
        name: null,
        metered: false,
        routerMac: null,
      ));
    }

    testWidgets('starting the app in a trusted network raises nothing', (
      tester,
    ) async {
      await arm();
      await pumpApp(tester, settle: false);
      channel.emitStatus(ConnectionStatus.disconnected);
      await letItStart(tester);

      expect(channel.startedWith, isEmpty);
    });

    testWidgets('a list still being read is waited for, not taken for none', (
      tester,
    ) async {
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'Berlin'),
            ),
          );
      await container
          .read(autoConnectControllerProvider.notifier)
          .set(enabled: true);
      await TrustedNetworksRepository(networkStore).change(
        (rules) => (
          trusted: const [TrustedNetwork(fingerprint: _home)],
          servers: rules.servers,
        ),
      );
      final reading = Completer<void>();
      networkStore.held = reading.future;
      await pumpApp(tester, settle: false);
      channel.emitStatus(ConnectionStatus.disconnected);
      await letItStart(tester);
      reading.complete();
      await letItStart(tester);

      expect(channel.startedWith, isEmpty);
    });

    testWidgets('starting it anywhere else raises the tunnel as before', (
      tester,
    ) async {
      system.network = (
        fingerprint: _cafe,
        name: null,
        metered: false,
        routerMac: null,
      );
      await arm();
      await pumpApp(tester, settle: false);
      channel.emitStatus(ConnectionStatus.disconnected);
      await letItStart(tester);

      expect(channel.startedWith, hasLength(1));
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('coming back to the network it was stopped in raises nothing', (
      tester,
    ) async {
      system.network = (
        fingerprint: _cafe,
        name: null,
        metered: false,
        routerMac: null,
      );
      await arm();
      await pumpApp(tester, settle: false);
      channel.emitStatus(ConnectionStatus.disconnected);
      await letItStart(tester);
      expect(channel.startedWith, hasLength(1));

      channel.emitStatus(ConnectionStatus.disconnected);
      await letItStart(tester);
      await comeBack(tester);

      expect(channel.startedWith, hasLength(1));
    });

    testWidgets('coming back somewhere else raises it again', (tester) async {
      system.network = (
        fingerprint: _cafe,
        name: null,
        metered: false,
        routerMac: null,
      );
      await arm();
      await pumpApp(tester, settle: false);
      channel.emitStatus(ConnectionStatus.disconnected);
      await letItStart(tester);

      channel.emitStatus(ConnectionStatus.disconnected);
      await letItStart(tester);
      system.network = (
        fingerprint: NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '172.16.0.0/24',
          gateway: '172.16.0.1',
        ),
        name: null,
        metered: false,
        routerMac: null,
      );
      await comeBack(tester);

      expect(channel.startedWith, hasLength(2));
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });
  });

  group('forgetting every network at once', () {
    Future<void> trustBoth(WidgetTester tester) async {
      await go(tester, AppRoutes.trustedNetworks);
      await trustCurrent(tester);
      system.network = (
        fingerprint: _cafe,
        name: null,
        metered: false,
        routerMac: null,
      );
      container.invalidate(currentNetworkProvider);
      await tester.pumpAndSettle();
      await trustCurrent(tester);
    }

    testWidgets('the button waits for a list worth clearing', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.trustedNetworks);
      expect(find.widgetWithText(AppButton, 'Forget all'), findsNothing);

      await trustCurrent(tester);
      expect(find.widgetWithText(AppButton, 'Forget all'), findsNothing);

      system.network = (
        fingerprint: _cafe,
        name: null,
        metered: false,
        routerMac: null,
      );
      container.invalidate(currentNetworkProvider);
      await tester.pumpAndSettle();
      await trustCurrent(tester);

      expect(find.widgetWithText(AppButton, 'Forget all'), findsOneWidget);
    });

    testWidgets('the whole list goes at once and comes back from the toast', (
      tester,
    ) async {
      await pumpApp(tester);
      await trustBoth(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Forget all'));
      await tester.pump();

      expect(networks(), isEmpty);
      expect(find.text('Nothing is trusted yet'), findsOneWidget);

      await undo(tester);

      expect(networks().map((network) => network.fingerprint), [_home, _cafe]);
    });
  });

  testWidgets('forgetting a network takes it out of the list', (tester) async {
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);
    system.network = (
      fingerprint: _cafe,
      name: null,
      metered: false,
      routerMac: null,
    );
    container.invalidate(currentNetworkProvider);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Stop trusting'));
    await tester.pump();

    expect(networks(), isEmpty);
    expect(find.text('Nothing is trusted yet'), findsOneWidget);

    await undo(tester);

    expect(networks().single.fingerprint, _home);
  });

  testWidgets('a forgotten network comes back to the place it held', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);
    system.network = (
      fingerprint: _cafe,
      name: null,
      metered: false,
      routerMac: null,
    );
    container.invalidate(currentNetworkProvider);
    await tester.pumpAndSettle();
    await trustCurrent(tester);

    await tester.tap(
      find.descendant(
        of: find.ancestor(
          of: find.textContaining('192.168.1.0/24'),
          matching: find.byType(AppListTile),
        ),
        matching: find.byTooltip('Stop trusting'),
      ),
    );
    await tester.pump();
    expect(networks().single.fingerprint, _cafe);

    await undo(tester);

    expect(networks().map((network) => network.fingerprint), [_home, _cafe]);
  });

  testWidgets('a network forgotten since stays out when its neighbour comes '
      'back', (tester) async {
    await pumpApp(tester);
    final controller = container.read(
      trustedNetworksControllerProvider.notifier,
    );
    await controller.trust((
      fingerprint: _home,
      name: null,
      metered: false,
      routerMac: null,
    ));
    await controller.trust((
      fingerprint: _cafe,
      name: null,
      metered: false,
      routerMac: null,
    ));
    final before = networks();

    await controller.forget(const TrustedNetwork(fingerprint: _home));
    await controller.forget(const TrustedNetwork(fingerprint: _cafe));
    await controller.restore([before.first], before: before);

    expect(networks().single.fingerprint, _home);
  });

  testWidgets('a caption comes back with the network it was taken with', (
    tester,
  ) async {
    await pumpApp(tester);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);
    await container
        .read(trustedNetworksControllerProvider.notifier)
        .rename(const TrustedNetwork(fingerprint: _home), 'Home');
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(AppButton, 'Stop trusting'));
    await tester.pump();
    expect(networks(), isEmpty);

    await undo(tester);

    expect(networks().single.label, 'Home');
  });

  testWidgets('a server taken off a network comes back from the toast', (
    tester,
  ) async {
    await pumpApp(tester);
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: 'b',
            json: amneziaServerJson(name: 'Tallinn'),
          ),
        );
    await container
        .read(networkServersControllerProvider.notifier)
        .choose(NetworkTransport.wifi, serverId: 'b', container: 'amnezia-awg');
    await go(tester, AppRoutes.trustedNetworks);

    await tester.tap(find.byTooltip('Back to the active server'));
    await tester.pump();
    expect(container.read(networkServersControllerProvider).value, isEmpty);

    await undo(tester);

    expect(
      container.read(networkServersControllerProvider).value?.single,
      const NetworkServerRule(
        transport: NetworkTransport.wifi,
        serverId: 'b',
        container: 'amnezia-awg',
      ),
    );
  });
}
