import 'dart:typed_data';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/settings/start_record_codec.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_fallback.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/start_guard.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/start_guard_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final class _FakeSystemChannel extends SystemChannelDefaults {
  List<ProcessExit> exits = const [];
  final List<DateTime> asked = <DateTime>[];

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<List<ProcessExit>> processExits({required DateTime since}) async {
    asked.add(since);
    return exits;
  }
}

final DateTime _leftAt = DateTime(2026, 9, 12, 9);

void main() {
  // The statistics controller watches the app lifecycle, which needs a binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late _FakeSystemChannel system;
  late ProviderContainer container;

  Future<void> start({StartRecord? left}) async {
    channel = FakeTunnelChannel();
    system = _FakeSystemChannel();
    SharedPreferencesAsyncPlatform.instance = left == null
        ? InMemorySharedPreferencesAsync.empty()
        : InMemorySharedPreferencesAsync.withData({
            startRecordKey: encodeStartRecord(left),
          });
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        systemChannelProvider.overrideWithValue(system),
        ...TestStores().overrides,
      ],
    );
    addTearDown(() async {
      container.dispose();
      await channel.dispose();
    });
    await container
        .read(serversControllerProvider.notifier)
        .add(decodeServer(id: 'a', json: amneziaServerJson()));
    container.read(startGuardControllerProvider);
  }

  StartGuardController guard() =>
      container.read(startGuardControllerProvider.notifier);

  StartRecord record() => container.read(startGuardControllerProvider);

  StartRecord stored() => decodeStartRecord(
    container.read(sharedPreferencesProvider).getString(startRecordKey),
  );

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<void> raiseAndLose(String serverId) async {
    await guard().raising(serverId);
    await container.read(connectionStateControllerProvider.notifier).connect();
    await settle();
    channel.emitFailure(const TunnelFailure(TunnelFailureReason.engineStopped));
    await settle();
  }

  group('an automatic raise', () {
    test('an engine that stops under it counts against the server', () async {
      await start();

      await raiseAndLose('a');

      expect(record(), const StartRecord(failures: 1, serverId: 'a'));
      expect(stored(), record());
    });

    test('two in a row hold that server back', () async {
      await start();

      await raiseAndLose('a');
      await raiseAndLose('a');

      expect(guard().holdsBack('a'), isTrue);
    });

    test('a failure of another kind ends it and counts nothing', () async {
      await start(left: const StartRecord(failures: 1, serverId: 'a'));

      await guard().raising('a');
      channel.emitStatus(ConnectionStatus.connecting);
      await settle();
      channel.emitFailure(
        const TunnelFailure(TunnelFailureReason.handshakeTimeout),
      );
      await settle();

      expect(record(), const StartRecord(failures: 1, serverId: 'a'));
    });

    test('a stop ends it and counts nothing', () async {
      await start();

      await guard().raising('a');
      channel.emitStatus(ConnectionStatus.connecting);
      await settle();
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();

      expect(record(), const StartRecord(serverId: 'a'));
    });

    /// The chain is done by the time the reason of the stop arrives.
    test('an engine that stops on the last way in of a chain counts', () async {
      await start();
      await container
          .read(connectionFallbackEnabledControllerProvider.notifier)
          .set(enabled: true);

      await guard().raising('a');
      await container
          .read(connectionFallbackControllerProvider.notifier)
          .connect();
      await settle();
      channel.emitFailure(
        const TunnelFailure(TunnelFailureReason.engineStopped),
      );
      await settle();

      expect(
        container.read(connectionFallbackControllerProvider).phase,
        FallbackPhase.exhausted,
      );
      expect(record(), const StartRecord(failures: 1, serverId: 'a'));
    });
  });

  group('a raise the previous run left under way', () {
    final left = StartRecord(failures: 1, serverId: 'a', raisingSince: _leftAt);

    /// At start the platform answers `disconnected` before the old raise is known.
    test('outlives the first status of the run and counts a crash', () async {
      await start(left: left);
      channel.emitStatus(ConnectionStatus.connecting);
      await settle();
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();
      system.exits = [
        ProcessExit(
          process: 'io.verqis.client:verqisXrayService',
          crashed: true,
          at: _leftAt.add(const Duration(seconds: 3)),
        ),
      ];

      await guard().recover();

      expect(system.asked, [_leftAt]);
      expect(record(), const StartRecord(failures: 2, serverId: 'a'));
      expect(stored(), record());
    });

    test('is dropped without counting when nothing crashed', () async {
      await start(left: left);
      system.exits = [
        ProcessExit(
          process: 'io.verqis.client',
          crashed: false,
          at: _leftAt.add(const Duration(seconds: 3)),
        ),
      ];

      await guard().recover();
      await guard().recover();

      expect(system.asked, hasLength(1));
      expect(record(), const StartRecord(failures: 1, serverId: 'a'));
    });
  });

  group('a tunnel that holds', () {
    testWidgets('for fifteen seconds takes the count away', (tester) async {
      await start(left: const StartRecord(failures: 2, serverId: 'a'));

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      expect(record().failures, 2);
      await tester.pump(startSurvival);

      expect(record(), StartRecord.clean);
      expect(
        container.read(sharedPreferencesProvider).getString(startRecordKey),
        isNull,
      );
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('for less than that leaves the count as it was', (
      tester,
    ) async {
      await start(left: const StartRecord(failures: 2, serverId: 'a'));

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump(const Duration(seconds: 10));
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump(const Duration(seconds: 10));

      expect(record(), const StartRecord(failures: 2, serverId: 'a'));
    });
  });
}
