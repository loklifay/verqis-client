import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/desktop/elevation.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/data/traffic/dpi_engine_plan.dart';
import 'package:verqis_client/domain/traffic/dpi_service.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/traffic/dpi_engine_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/fake_service.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/traffic/split_driver_test.dart' show FakeElevator;
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeService service;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setBool(dpiBypassEnabledKey, true);
    await preferences.setStringList(dpiServicesKey, [DpiService.youtube.name]);
    service = FakeService();
    final client = ServiceClient(service.connect);
    addTearDown(client.dispose);
    await client.statuses.firstWhere((status) => status == ServiceStatus.ready);
    final channel = FakeTunnelChannel();
    addTearDown(channel.dispose);
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, client: client).overrides,
        ...TestStores().overrides,
        onDesktopHostProvider.overrideWithValue(true),
        dpiEngineProvider.overrideWithValue(
          ServiceDpiEngine(client, FakeElevator(ElevationOutcome.succeeded)),
        ),
      ],
    );
    addTearDown(container.dispose);
  });

  Iterable<Object?> asked() => service.requests.where(
    (request) => request['method'] == ServiceProtocol.methodDpiStatus,
  );

  Future<void> hold(String component) async {
    service
      ..dpiEngine = <String, Object?>{'component': component}
      ..notify(ServiceProtocol.notifyDpi, const <String, Object?>{});
    await pumpEventQueue();
  }

  test('a component the service installed by itself is in the next config, '
      'asked for once', () async {
    await container
        .read(serversControllerProvider.notifier)
        .add(decodeServer(id: 'a', json: amneziaServerJson()));
    container
      ..listen(dpiEngineControllerProvider, (_, _) {})
      ..listen(activeTunnelConfigProvider, (_, _) {});
    await container.read(trafficPolicyControllerProvider.future);
    await container.read(dpiEngineControllerProvider.future);
    Object? planned() => switch (container.read(activeTunnelConfigProvider)) {
      Success(:final value) => value[DpiEngineKeys.plan],
      final other => fail('expected a config, got $other'),
    };
    await pumpEventQueue();
    expect(planned(), isNull);
    final before = asked().length;

    await hold('installed');

    expect(planned(), isNotNull);
    expect(asked(), hasLength(before + 1));
  });

  test(
    'an upgrade that ends while the state is being asked is not missed',
    () async {
      container.listen(desktopServiceStatusProvider, (_, _) {});
      await pumpEventQueue();
      service.unanswered.add(ServiceProtocol.methodDpiStatus);
      container.listen(dpiEngineControllerProvider, (_, _) {});
      await pumpEventQueue();
      expect(asked(), hasLength(1));

      service.dpiEngine = <String, Object?>{'component': 'installed'};
      service.notify(ServiceProtocol.notifyDpi, const <String, Object?>{});
      await pumpEventQueue();
      service.release();

      final status = await container.read(dpiEngineControllerProvider.future);
      expect(status.component, DpiComponent.installed);
    },
  );
}
