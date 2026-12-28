import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/desktop/service_setting_sync.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/features/import/lan_import_providers.dart';
import 'package:verqis_client/features/import/lan_ports_setting.dart';
import 'package:verqis_client/features/networks/network_rules_setting.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/traffic/invisibility_setting.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';

const Duration _deadline = Duration(milliseconds: 50);

void main() {
  late FakeService service;
  late ServiceClient client;
  late ProviderContainer container;

  setUp(() => service = FakeService());

  tearDown(() async {
    container.dispose();
    await client.dispose();
  });

  /// Built in the test body: a client that connects in `setUp` never finishes.
  Future<void> pumpSync(WidgetTester tester) async {
    client = ServiceClient(service.connect, _deadline, _deadline);
    container = ProviderContainer(
      overrides: [
        serviceClientProvider.overrideWithValue(client),
        desktopServiceStatusProvider.overrideWith((ref) => client.statuses),
        onDesktopHostProvider.overrideWithValue(true),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ServiceSettingSync(
          setting: LanPortsSetting(),
          child: SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<Object?> portsSent() => [
    for (final request in service.requests)
      if (request['method'] == ServiceProtocol.methodLocalPorts)
        (request['params']! as Map<String, Object?>)['ports'],
  ];

  testWidgets('ports open to the local network are stated again on the call '
      'connection that replaced one gone silent', (tester) async {
    await pumpSync(tester);
    container.read(lanOpenPortsProvider.notifier).open(8421);
    await tester.pumpAndSettle();
    expect(portsSent(), [
      [8421],
    ]);

    service.unanswered.add(ServiceProtocol.methodStatus);
    final failed = expectLater(
      client.call(ServiceProtocol.methodStatus),
      throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
    );
    await tester.pump(_deadline * 2);
    await failed;
    await tester.pumpAndSettle();

    expect(client.status, ServiceStatus.ready);
    expect(portsSent(), [
      [8421],
      [8421],
    ]);
  });

  testWidgets('the last trusted network forgotten while the service was away '
      'is forgotten there by the window that comes after', (tester) async {
    const home = NetworkFingerprint(
      transport: NetworkTransport.wifi,
      subnet: '192.168.1.0/24',
    );
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final networks = InMemorySecureStore();
    Future<void> pumpRules() async {
      client = ServiceClient(service.connect, _deadline, _deadline);
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          ...TestStores(trustedNetworks: networks).overrides,
          serviceClientProvider.overrideWithValue(client),
          desktopServiceStatusProvider.overrideWith((ref) => client.statuses),
          onDesktopHostProvider.overrideWithValue(true),
          trustedNetworksSupportedProvider.overrideWithValue(true),
          networkRulesInServiceProvider.overrideWithValue(true),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ServiceSettingSync(
            setting: NetworkRulesSetting(),
            child: SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    List<Object?> trustedSent() => [
      for (final request in service.requests)
        if (request['method'] == ServiceProtocol.methodNetworkRules)
          (request['params']! as Map<String, Object?>)['trusted'],
    ];

    await pumpRules();
    await container.read(trustedNetworksControllerProvider.future);
    await container.read(trustedNetworksControllerProvider.notifier).trust((
      fingerprint: home,
      name: null,
      metered: false,
      routerMac: null,
    ));
    await tester.pumpAndSettle();
    expect(trustedSent(), hasLength(1));

    service.die();
    await tester.pumpAndSettle();
    await container
        .read(trustedNetworksControllerProvider.notifier)
        .forget(const TrustedNetwork(fingerprint: home));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await client.dispose();

    service.running = true;
    await pumpRules();
    await container.read(trustedNetworksControllerProvider.future);
    await tester.pumpAndSettle();

    expect(trustedSent().last, isEmpty);
  });

  group('invisibility', () {
    late SharedPreferencesWithCache preferences;
    late InMemorySecureStore policies;

    setUp(() async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      policies = InMemorySecureStore();
    });

    Future<void> pumpWindow(WidgetTester tester) async {
      client = ServiceClient(service.connect, _deadline, _deadline);
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          ...TestStores(trafficPolicy: policies).overrides,
          serviceClientProvider.overrideWithValue(client),
          desktopServiceStatusProvider.overrideWith((ref) => client.statuses),
          onDesktopHostProvider.overrideWithValue(true),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ServiceSettingSync(
            setting: InvisibilitySetting(),
            child: SizedBox(),
          ),
        ),
      );
      await container.read(trafficPolicyControllerProvider.future);
      await tester.pumpAndSettle();
    }

    Future<void> closeWindow(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await client.dispose();
    }

    List<Object?> stated() => [
      for (final request in service.requests)
        if (request['method'] == ServiceProtocol.methodInvisibility)
          (request['params']! as Map<String, Object?>)['enabled'],
    ];

    Future<void> switchOffUnheard(WidgetTester tester) async {
      await pumpWindow(tester);
      final policy = container.read(trafficPolicyControllerProvider.notifier);
      await policy.setInvisibleOnLan(enabled: true);
      await tester.pumpAndSettle();
      expect(stated(), [true]);

      service.die();
      await tester.pumpAndSettle();
      await policy.setInvisibleOnLan(enabled: false);
      await tester.pumpAndSettle();
      await closeWindow(tester);
      service.running = true;
    }

    testWidgets('switched off under a ready service is off there at once', (
      tester,
    ) async {
      await pumpWindow(tester);
      final policy = container.read(trafficPolicyControllerProvider.notifier);

      await policy.setInvisibleOnLan(enabled: true);
      await tester.pumpAndSettle();
      await policy.setInvisibleOnLan(enabled: false);
      await tester.pumpAndSettle();

      expect(stated(), [true, false]);
    });

    testWidgets('switched off while the service was away is switched off there '
        'by the window that comes after, once', (tester) async {
      await switchOffUnheard(tester);

      await pumpWindow(tester);
      expect(stated(), [true, false]);

      await closeWindow(tester);
      await pumpWindow(tester);
      expect(stated(), [true, false]);
    });

    testWidgets('is not switched off from settings that did not read', (
      tester,
    ) async {
      await switchOffUnheard(tester);

      policies.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );
      await pumpWindow(tester);
      expect(stated(), [true]);

      await closeWindow(tester);
      policies.loadFailure = null;
      await pumpWindow(tester);
      expect(stated(), [true, false]);
    });
  });
}
