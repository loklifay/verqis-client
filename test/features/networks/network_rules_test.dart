import 'dart:async';
import 'dart:typed_data';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/desktop/fake_service.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const NetworkFingerprint _homeFingerprint = NetworkFingerprint(
  transport: NetworkTransport.wifi,
  subnet: '192.168.1.0/24',
  gateway: '192.168.1.1',
);

const ObservedNetwork _home = (
  fingerprint: _homeFingerprint,
  name: 'FRITZ!Box',
  metered: false,
  routerMac: null,
);

/// On this platform the network comes from the service, not from a channel.
final class _EmptySystemChannel extends SystemChannelDefaults {
  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<ObservedNetwork?> currentNetwork() async =>
      throw StateError('the network comes from the service here');
}

void main() {
  late FakeTunnelChannel channel;
  late FakeService service;
  late StreamController<ServiceStatus> statuses;
  late ProviderContainer container;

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
        ...TestService(
          channel: channel,
          service: service,
          statuses: statuses.stream,
        ).overrides,
        ...TestStores().overrides,
        systemChannelProvider.overrideWithValue(_EmptySystemChannel()),
        onDesktopHostProvider.overrideWithValue(true),
        trustedNetworksSupportedProvider.overrideWithValue(true),
        networkRulesInServiceProvider.overrideWithValue(true),
      ],
    );
  }

  setUp(() async {
    channel = FakeTunnelChannel();
    service = FakeService();
    // Not broadcast: a status said before the screen subscribes is kept.
    statuses = StreamController<ServiceStatus>()..add(ServiceStatus.ready);
    await build();
  });

  tearDown(() async {
    container.dispose();
    await statuses.close();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String location) async {
    container.read(routerProvider).go(location);
    await tester.pumpAndSettle();
  }

  Future<void> standIn(WidgetTester tester, ObservedNetwork? network) async {
    channel.emitStatus(ConnectionStatus.disconnected, currentNetwork: network);
    await tester.pumpAndSettle();
  }

  /// The socket to the service is real asynchrony the fake clock does not turn.
  Future<void> letItReachTheService(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pumpAndSettle();
  }

  Map<String, Object?>? sentRules() {
    for (final request in service.requests.reversed) {
      if (request['method'] == ServiceProtocol.methodNetworkRules) {
        return request['params'] as Map<String, Object?>;
      }
    }
    return null;
  }

  Future<void> trustCurrent(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(AppButton, 'Trust this network'));
    await tester.pumpAndSettle();
  }

  List<TrustedNetwork> networks() =>
      container.read(trustedNetworksControllerProvider).value ?? const [];

  testWidgets('the network the service is standing in is what is offered', (
    tester,
  ) async {
    await pumpApp(tester);
    await standIn(tester, _home);
    await go(tester, AppRoutes.trustedNetworks);

    expect(find.text('FRITZ!Box'), findsWidgets);
    expect(find.text('192.168.1.0/24 · 192.168.1.1'), findsWidgets);

    await trustCurrent(tester);

    expect(networks().single.fingerprint, _homeFingerprint);
    expect(networks().single.name, 'FRITZ!Box');
  });

  testWidgets('a machine on no network has nothing to add', (tester) async {
    await pumpApp(tester);
    await standIn(tester, null);
    await go(tester, AppRoutes.trustedNetworks);

    expect(find.text('No network'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Trust this network'), findsNothing);
  });

  testWidgets('the rules reach the service rather than the config', (
    tester,
  ) async {
    await pumpApp(tester);
    await standIn(tester, _home);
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
    await letItReachTheService(tester);

    expect(sentRules(), <String, Object?>{
      'trusted': [
        <String, Object?>{
          'transport': 'wifi',
          'subnet': '192.168.1.0/24',
          'gateway': '192.168.1.1',
        },
      ],
      'connect': false,
    });

    final config = switch (container.read(activeTunnelConfigProvider)) {
      Success(:final value) => value,
      _ => fail('expected a config'),
    };
    expect(config.containsKey('trustedNetworks'), isFalse);
  });

  testWidgets('automatic connection travels with the rules', (tester) async {
    await pumpApp(tester);
    await standIn(tester, _home);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);
    await letItReachTheService(tester);

    await container
        .read(autoConnectControllerProvider.notifier)
        .set(enabled: true);
    await letItReachTheService(tester);

    expect(sentRules()?['connect'], isTrue);
  });

  testWidgets('forgetting the last network is stated out loud', (tester) async {
    await pumpApp(tester);
    await standIn(tester, _home);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);
    await letItReachTheService(tester);

    await tester.tap(find.byTooltip('Stop trusting'));
    await letItReachTheService(tester);

    expect(networks(), isEmpty);
    expect(sentRules(), <String, Object?>{'trusted': [], 'connect': false});
  });

  testWidgets('a whole list taken back reaches the service in one request', (
    tester,
  ) async {
    await pumpApp(tester);
    final controller = container.read(
      trustedNetworksControllerProvider.notifier,
    );
    await controller.trust((
      fingerprint: _homeFingerprint,
      name: null,
      metered: false,
      routerMac: null,
    ));
    await controller.trust((
      fingerprint: const NetworkFingerprint(
        transport: NetworkTransport.ethernet,
        subnet: '10.0.0.0/24',
        gateway: '10.0.0.1',
      ),
      name: null,
      metered: false,
      routerMac: null,
    ));
    await letItReachTheService(tester);
    final before = networks();
    await controller.forgetAll();
    await letItReachTheService(tester);
    final sent = service.requests.length;

    await controller.restore(before, before: before);
    await letItReachTheService(tester);

    expect(
      service.requests
          .skip(sent)
          .where(
            (request) =>
                request['method'] == ServiceProtocol.methodNetworkRules,
          ),
      hasLength(1),
    );
    expect(sentRules()?['trusted'], hasLength(2));
  });

  testWidgets('a list emptied while the service was away is stated when it '
      'comes back', (tester) async {
    await pumpApp(tester);
    await standIn(tester, _home);
    await go(tester, AppRoutes.trustedNetworks);
    await trustCurrent(tester);
    await letItReachTheService(tester);
    expect(sentRules()?['trusted'], hasLength(1));

    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Stop trusting'));
    await letItReachTheService(tester);
    expect(
      sentRules()?['trusted'],
      hasLength(1),
      reason: 'the service was away',
    );

    statuses.add(ServiceStatus.ready);
    await letItReachTheService(tester);

    expect(networks(), isEmpty);
    expect(sentRules(), <String, Object?>{'trusted': [], 'connect': false});
  });

  group('the strict kill switch contradicts a rule', () {
    Future<void> block(WidgetTester tester) async {
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitch(KillSwitchMode.strict);
      await tester.pumpAndSettle();
    }

    testWidgets('trusting a network offers the choice and can be refused', (
      tester,
    ) async {
      await pumpApp(tester);
      await standIn(tester, _home);
      await block(tester);
      await go(tester, AppRoutes.trustedNetworks);
      await trustCurrent(tester);

      expect(find.text('Soften the kill switch?'), findsOneWidget);
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(networks(), isEmpty);
      expect(
        container.read(trafficPolicyControllerProvider).value?.killSwitch,
        KillSwitchMode.strict,
      );
    });

    testWidgets('accepting it drops the mode and makes the entry', (
      tester,
    ) async {
      await pumpApp(tester);
      await standIn(tester, _home);
      await block(tester);
      await go(tester, AppRoutes.trustedNetworks);
      await trustCurrent(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();

      expect(networks().single.fingerprint, _homeFingerprint);
      expect(
        container.read(trafficPolicyControllerProvider).value?.killSwitch,
        KillSwitchMode.soft,
      );
    });

    testWidgets('a mode turned on afterwards is said out loud too', (
      tester,
    ) async {
      await pumpApp(tester);
      await standIn(tester, _home);
      await go(tester, AppRoutes.trustedNetworks);
      await trustCurrent(tester);

      expect(
        find.text('«Always» blocks in a trusted network too'),
        findsNothing,
      );

      await block(tester);

      expect(
        find.text('«Always» blocks in a trusted network too'),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(AppButton, 'Switch to «While connected»'),
      );
      await tester.pumpAndSettle();

      expect(
        container.read(trafficPolicyControllerProvider).value?.killSwitch,
        KillSwitchMode.soft,
      );
      expect(networks(), hasLength(1));
    });
  });

  testWidgets('a client with no rules says nothing at all', (tester) async {
    await pumpApp(tester);
    await standIn(tester, _home);
    await go(tester, AppRoutes.trustedNetworks);
    await letItReachTheService(tester);

    expect(sentRules(), isNull);
  });

  testWidgets('there is no page for a permission nobody needs', (tester) async {
    await pumpApp(tester);
    await standIn(tester, _home);
    await go(tester, AppRoutes.trustedNetworks);

    expect(find.text('Network names'), findsNothing);
  });

  group('the automatic connection before the service is there', () {
    Future<void> frames(WidgetTester tester) async {
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> openWithNoService(WidgetTester tester) async {
      service.running = false;
      channel.statusFailure = const TunnelFailure(
        TunnelFailureReason.serviceUnavailable,
      );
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
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await frames(tester);
      expect(channel.startedWith, isEmpty);
    }

    Future<void> serviceSays(
      WidgetTester tester,
      ConnectionStatus status,
    ) async {
      channel
        ..statusFailure = null
        ..startFailure = null
        ..emitStatus(status);
      await frames(tester);
      // The client's own retry finds the service and leaves no timer behind.
      service.running = true;
      await tester.pump(const Duration(seconds: 10));
      await frames(tester);
    }

    testWidgets('waits for it and raises the tunnel once', (tester) async {
      await openWithNoService(tester);

      await serviceSays(tester, ConnectionStatus.disconnected);
      await serviceSays(tester, ConnectionStatus.disconnected);

      expect(channel.startedWith, hasLength(1));
    });

    testWidgets('leaves a session the service holds alone', (tester) async {
      await openWithNoService(tester);

      await serviceSays(tester, ConnectionStatus.connected);
      await serviceSays(tester, ConnectionStatus.disconnected);

      expect(channel.startedWith, isEmpty);
    });

    testWidgets('raises nothing once switched off meanwhile', (tester) async {
      await openWithNoService(tester);
      await container
          .read(autoConnectControllerProvider.notifier)
          .set(enabled: false);

      await serviceSays(tester, ConnectionStatus.disconnected);

      expect(channel.startedWith, isEmpty);
    });

    testWidgets('raises nothing after a try and a stop of the person', (
      tester,
    ) async {
      await openWithNoService(tester);
      channel
        ..startFailure = const TunnelFailure(
          TunnelFailureReason.serviceUnavailable,
        )
        ..stopFailure = const TunnelFailure(
          TunnelFailureReason.serviceUnavailable,
        );
      final connection = container.read(
        connectionFallbackControllerProvider.notifier,
      );
      await connection.connect();
      await frames(tester);
      await connection.disconnect();
      await frames(tester);
      final tried = channel.startedWith.length;

      await serviceSays(tester, ConnectionStatus.disconnected);

      expect(channel.startedWith, hasLength(tried));
    });
  });
}
