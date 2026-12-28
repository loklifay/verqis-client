import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/net/port_mapper_client.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_lease.dart';
import 'package:verqis_client/features/ports/port_mapper_providers.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// A pool of three ports in memory, held by this one device.
final class FakePortMapper implements PortMapper {
  bool allowed = true;
  final Set<int> taken = {};
  final Set<int> outside = {};
  final List<int?> asked = [];
  final Map<int, PortLease> held = {};

  @override
  Future<PortMapperAnswer<PortMapperStatus>> status() async => allowed
      ? PortMapperGranted(
          PortMapperStatus(
            allowed: true,
            limit: 3,
            pool: const [PortRange(20000, 20002)],
            leases: held.values.toList(),
          ),
        )
      : const PortMapperRefused(PortMapperRefusal.forbidden);

  @override
  Future<PortMapperAnswer<List<PortLease>>> open({
    required ForwardedProtocol protocol,
    int? port,
    String name = '',
    Duration? lifetime,
  }) async {
    asked.add(port);
    if (port != null && taken.contains(port)) {
      return const PortMapperRefused(PortMapperRefusal.taken);
    }
    if (outside.contains(port)) {
      return const PortMapperRefused(PortMapperRefusal.outsidePool);
    }
    final number =
        port ??
        [20000, 20001, 20002].firstWhere(
          (free) => !taken.contains(free) && !outside.contains(free),
        );
    final lease = PortLease(
      protocol: ForwardedProtocol.tcp,
      external: number,
      internal: number,
      origin: PortLeaseOrigin.app,
      name: name,
      expires: lifetime == null ? null : DateTime(2026, 12, 7, 12),
    );
    held[number] = lease;
    return PortMapperGranted([lease]);
  }

  @override
  Future<PortMapperAnswer<void>> close(
    ForwardedProtocol protocol,
    int port,
  ) async => held.remove(port) == null
      ? const PortMapperRefused(PortMapperRefusal.notFound)
      : const PortMapperGranted(null);
}

void main() {
  late FakePortMapper mapper;
  late ProviderContainer container;
  late FakeTunnelChannel channel;

  /// The application as it starts, over the same preferences.
  late ProviderContainer Function() start;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    mapper = FakePortMapper();
    channel = FakeTunnelChannel();
    start = () => ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        portMapperTargetProvider.overrideWithValue((
          serverId: 'server-1',
          address: '10.8.1.0',
        )),
        sessionPortMapperProvider.overrideWith((ref) async => mapper),
      ],
    );
    container = start();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  group('what the server says the device may hold', () {
    test('a granted device sees its pool and its limit', () async {
      final status = await container.read(
        portMapperStatusControllerProvider.future,
      );

      expect(status?.allowed, isTrue);
      expect(status?.limit, 3);
    });

    test('a device without the grant is told it is not allowed', () async {
      mapper.allowed = false;

      final status = await container.read(
        portMapperStatusControllerProvider.future,
      );

      expect(status?.allowed, isFalse);
    });

    test('a port opened shows up in the next answer', () async {
      await container.read(portMapperStatusControllerProvider.future);

      final refusal = await container
          .read(portMapperStatusControllerProvider.notifier)
          .open(protocol: ForwardedProtocol.tcp, port: 20001);
      final status = await container.read(
        portMapperStatusControllerProvider.future,
      );

      expect(refusal, isNull);
      expect(status?.leases.single.external, 20001);
    });

    test('a refusal comes back with its reason', () async {
      mapper.taken.add(20001);
      await container.read(portMapperStatusControllerProvider.future);

      final refusal = await container
          .read(portMapperStatusControllerProvider.notifier)
          .open(protocol: ForwardedProtocol.tcp, port: 20001);

      expect(refusal, PortMapperRefusal.taken);
    });
  });

  group('the port for the connection', () {
    Future<PortLease?> take() async {
      container.listen(sessionPortProvider, (_, _) {});
      await container.read(sessionPortMapperProvider.future);
      await container
          .read(sessionPortEnabledProvider.notifier)
          .set(enabled: true);
      for (var turn = 0; turn < 10; turn++) {
        await Future<void>.delayed(Duration.zero);
      }
      return container.read(sessionPortProvider);
    }

    testWidgets('is held with no screen of it open, and let go with the '
        'switch', (tester) async {
      final enabled = container.read(sessionPortEnabledProvider.notifier);
      await enabled.set(enabled: true);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(mapper.asked, [null]);

      await tester.pump(const Duration(minutes: 1));
      expect(mapper.asked, [null, 20000]);

      await enabled.set(enabled: false);
      await tester.pump(const Duration(minutes: 3));
      expect(mapper.asked, hasLength(2));
    });

    test('stays off until it is turned on', () async {
      container.listen(sessionPortProvider, (_, _) {});
      await container.read(sessionPortMapperProvider.future);

      expect(container.read(sessionPortProvider), isNull);
      expect(mapper.asked, isEmpty);
    });

    test('takes any free port of the pool, for a while', () async {
      final lease = await take();

      expect(lease?.external, 20000);
      expect(lease?.forSession, isTrue);
    });

    test('asks for the same number again on the same server', () async {
      await take();
      container.invalidate(sessionPortProvider);
      for (var turn = 0; turn < 10; turn++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(mapper.asked, [null, 20000]);
    });

    test(
      'asks for the same number after the application is started again',
      () async {
        await take();
        container.dispose();
        container = start();

        final lease = await take();

        expect(mapper.asked, [null, 20000]);
        expect(lease?.external, 20000);
      },
    );

    test('falls back to any port when its number left the pool', () async {
      await take();
      mapper.outside.add(20000);
      container.dispose();
      container = start();

      final lease = await take();

      expect(mapper.asked, [null, 20000, null]);
      expect(lease?.external, 20001);
    });

    test('falls back to any port when its number is taken', () async {
      await take();
      mapper.taken.add(20000);
      container.invalidate(sessionPortProvider);
      for (var turn = 0; turn < 10; turn++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(mapper.asked, [null, 20000, null]);
      expect(container.read(sessionPortProvider)?.external, 20001);
    });
  });
}
