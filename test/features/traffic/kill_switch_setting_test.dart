import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/traffic/split_driver.dart';
import 'package:verqis_client/data/traffic/traffic_repository.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/traffic/split_driver_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/desktop/fake_service.dart';
import '../../data/traffic/fake_split_driver.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// A policy store that answers its first read only once [open] is called.
final class _SlowStore implements SecureStore {
  final InMemorySecureStore stored = InMemorySecureStore();
  final Completer<void> _opened = Completer<void>();

  void open() => _opened.complete();

  @override
  Future<Result<Map<String, Object?>>> load() async {
    await _opened.future;
    return stored.load();
  }

  @override
  Future<Result<void>> save(Map<String, Object?> entries) =>
      stored.save(entries);

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) => throw UnsupportedError('the window saves the policy whole');
}

void main() {
  late FakeTunnelChannel channel;
  late FakeService service;
  late ServiceClient client;
  late StreamController<ServiceStatus> statuses;
  late ProviderContainer container;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    service = FakeService();
    statuses = StreamController<ServiceStatus>.broadcast();
  });

  tearDown(() async {
    container.dispose();
    await statuses.close();
    await client.dispose();
    await channel.dispose();
  });

  /// Built in the test body: a client that connects in `setUp` never finishes.
  Future<void> pumpApp(
    WidgetTester tester, {
    SplitDriver? driver,
    SecureStore? policies,
  }) async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    client = ServiceClient(service.connect);
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(
          channel: channel,
          client: client,
          statuses: statuses.stream,
        ).overrides,
        ...TestStores(trafficPolicy: policies).overrides,
        onDesktopHostProvider.overrideWithValue(true),
        if (driver != null) splitDriverProvider.overrideWithValue(driver),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  List<Object?> modesSent() => [
    for (final request in service.requests)
      if (request['method'] == ServiceProtocol.methodKillSwitch)
        (request['params']! as Map<String, Object?>)['mode'],
  ];

  Future<void> report(WidgetTester tester, ServiceStatus status) async {
    statuses.add(status);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, KillSwitchMode mode) async {
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setKillSwitch(mode);
    await tester.pumpAndSettle();
  }

  testWidgets('a mode nobody chose is not stated', (tester) async {
    await pumpApp(tester);
    await report(tester, ServiceStatus.ready);

    expect(modesSent(), isEmpty);
  });

  testWidgets('a mode chosen while the service was away is stated when it '
      'comes back', (tester) async {
    await pumpApp(tester);
    await report(tester, ServiceStatus.ready);

    await choose(tester, KillSwitchMode.strict);
    expect(modesSent(), <String>['strict']);

    await report(tester, ServiceStatus.unavailable);
    await choose(tester, KillSwitchMode.off);
    expect(modesSent(), <String>['strict'], reason: 'the service was away');

    await report(tester, ServiceStatus.ready);

    expect(modesSent(), <String>['strict', 'off']);
  });

  testWidgets('a quick switch back while a mode is on its way still reaches '
      'the service', (tester) async {
    await pumpApp(tester);
    await report(tester, ServiceStatus.ready);
    await choose(tester, KillSwitchMode.strict);

    service.unanswered.add(ServiceProtocol.methodKillSwitch);
    await choose(tester, KillSwitchMode.off);
    await choose(tester, KillSwitchMode.strict);
    expect(modesSent(), <String>['strict', 'off']);

    service.unanswered.clear();
    service.release();
    await tester.pumpAndSettle();

    expect(modesSent(), <String>['strict', 'off', 'strict']);
  });

  testWidgets('a change refused after the answer to the one before it is '
      'stated when the service comes back', (tester) async {
    await pumpApp(tester);
    await report(tester, ServiceStatus.ready);

    service.unanswered.add(ServiceProtocol.methodKillSwitch);
    await choose(tester, KillSwitchMode.strict);
    await choose(tester, KillSwitchMode.off);
    service.nextError = const ServiceError(-32603, 'refused');
    service.release();
    await tester.pumpAndSettle();
    expect(modesSent(), <String>['strict', 'off']);

    await report(tester, ServiceStatus.unavailable);
    await report(tester, ServiceStatus.ready);

    expect(modesSent(), <String>['strict', 'off', 'off']);
  });

  testWidgets('a mode in force but not written down says so and is stated '
      'again when the service comes back', (tester) async {
    await pumpApp(tester);
    await report(tester, ServiceStatus.ready);

    service.nextError = const ServiceError(
      ServiceErrorCode.killSwitchUnsaved,
      'kill_switch_unsaved',
    );
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setKillSwitch(KillSwitchMode.strict);
    await tester.pump();
    await tester.pump();

    expect(
      container.read(toastQueueProvider).visible.map((toast) => toast.title),
      contains('The mode is in force, but the next start will not keep it'),
    );

    await report(tester, ServiceStatus.unavailable);
    await report(tester, ServiceStatus.ready);

    expect(modesSent(), <String>['strict', 'strict']);
  });

  for (final state in [
    KillSwitchState.blocking,
    KillSwitchState.kept,
    KillSwitchState.switchedOff,
  ]) {
    testWidgets('a service found ${state.name} is told the switch is off', (
      tester,
    ) async {
      await pumpApp(tester);
      container.read(killSwitchStateControllerProvider.notifier).report(state);

      await report(tester, ServiceStatus.ready);

      expect(modesSent(), <String>['off']);
    });
  }

  testWidgets('a policy still being read says no mode over the one the '
      'service holds', (tester) async {
    final policies = _SlowStore();
    await TrafficRepository(policies.stored)
        .save(TrafficPolicy(killSwitch: KillSwitchMode.strict));
    await pumpApp(tester, policies: policies);
    container
        .read(killSwitchStateControllerProvider.notifier)
        .report(KillSwitchState.blocking);

    await report(tester, ServiceStatus.ready);
    expect(modesSent(), isEmpty);

    policies.open();
    await tester.pumpAndSettle();

    expect(modesSent(), <String>['strict']);
  });

  testWidgets('a policy that did not read says no mode over the one the '
      'service holds', (tester) async {
    await pumpApp(
      tester,
      policies: InMemorySecureStore(
        loadFailure: const StorageFailure(StorageFailureReason.unreadable),
      ),
    );
    container
        .read(killSwitchStateControllerProvider.notifier)
        .report(KillSwitchState.blocking);

    await report(tester, ServiceStatus.ready);

    expect(modesSent(), isEmpty);
  });

  for (final installed in [true, false]) {
    testWidgets('a strict mode with chosen programs is not stated before the '
        'driver answers, ${installed ? 'ready' : 'missing'}', (tester) async {
      const bank = r'C:\Program Files\Bank\bank.exe';
      final policies = InMemorySecureStore();
      await TrafficRepository(policies).save(
        TrafficPolicy(
          killSwitch: KillSwitchMode.strict,
          appsEnabled: true,
          appsMode: AppsMode.onlyListed,
          appPaths: [bank],
        ),
      );
      final driver = FakeSplitDriver(installed: installed)
        ..held = Completer<void>();
      await pumpApp(tester, driver: driver, policies: policies);
      await report(tester, ServiceStatus.ready);
      expect(modesSent(), isEmpty);

      driver.held?.complete();
      await tester.pumpAndSettle();

      final sent = service.requests.singleWhere(
        (request) => request['method'] == ServiceProtocol.methodKillSwitch,
      );
      expect(
        (sent['params']! as Map<String, Object?>)['onlyApps'],
        installed ? [bank] : isNull,
      );
    });
  }

  testWidgets('an including list of programs travels with the mode', (
    tester,
  ) async {
    await pumpApp(tester, driver: FakeSplitDriver(installed: true));
    await report(tester, ServiceStatus.ready);
    final controller = container.read(trafficPolicyControllerProvider.notifier);
    await controller.setAppPaths([r'C:\Program Files\Bank\bank.exe']);
    await controller.setAppsEnabled(enabled: true);
    await controller.setAppsMode(AppsMode.onlyListed);
    await choose(tester, KillSwitchMode.strict);

    final sent = service.requests.lastWhere(
      (request) => request['method'] == ServiceProtocol.methodKillSwitch,
    );
    expect((sent['params']! as Map<String, Object?>)['onlyApps'], [
      r'C:\Program Files\Bank\bank.exe',
    ]);
  });
}
