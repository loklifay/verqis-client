import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/desktop/service_setting_sync.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/settings/log_deadline_setting.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeService service;
  late ServiceClient client;
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  setUp(() => service = FakeService());

  tearDown(() async {
    container.dispose();
    await client.dispose();
    await channel.dispose();
  });

  /// Built in the test body: a client that connects in `setUp` never finishes.
  Future<void> pumpSync(WidgetTester tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    client = ServiceClient(service.connect);
    channel = FakeTunnelChannel();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, client: client).overrides,
        ...TestStores().overrides,
        onDesktopHostProvider.overrideWithValue(true),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ServiceSettingSync(
          setting: LogDeadlineSetting(),
          child: SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<Object?> stated() => [
    for (final request in service.requests)
      if (request['method'] == ServiceProtocol.methodLogUntil)
        (request['params']! as Map<String, Object?>)['untilMillis'],
  ];

  int? deadline() =>
      container.read(loggingUntilProvider)?.millisecondsSinceEpoch;

  testWidgets('the service hears the deadline of the log, the newest one and '
      'its end', (tester) async {
    await pumpSync(tester);
    expect(stated(), [0], reason: 'one kept from before may be out of date');

    await container
        .read(loggingEnabledControllerProvider.notifier)
        .set(enabled: true);
    await tester.pumpAndSettle();
    expect(stated().last, deadline());
    expect(deadline(), isNotNull);

    await container
        .read(loggingLifetimeControllerProvider.notifier)
        .set(LoggingLifetime.hour);
    await tester.pumpAndSettle();
    expect(stated().last, deadline());

    await container
        .read(loggingLifetimeControllerProvider.notifier)
        .set(LoggingLifetime.unlimited);
    await tester.pumpAndSettle();
    expect(stated().last, 0);
  });

  testWidgets('a session restates it, as its account may be another', (
    tester,
  ) async {
    await pumpSync(tester);
    await container
        .read(loggingEnabledControllerProvider.notifier)
        .set(enabled: true);
    await tester.pumpAndSettle();
    final before = stated().length;

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump();

    expect(stated(), hasLength(before + 1));
    expect(stated().last, deadline());
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  });
}
