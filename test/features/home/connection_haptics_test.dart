import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// Past the pause between the two beats of a failure.
const Duration _felt = Duration(milliseconds: 200);

void main() {
  late FakeTunnelChannel channel;
  final List<String?> asked = [];

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    asked.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            asked.add(call.arguments as String?);
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await channel.dispose();
  });

  /// The test host has nothing to buzz with, so the capability is answered.
  Future<ProviderContainer> start(
    WidgetTester tester, {
    bool supported = true,
  }) async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        hapticsSupportedProvider.overrideWithValue(supported),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pump();
    return container;
  }

  group('what the tunnel did, said by touch', () {
    testWidgets('a tunnel that came up is one beat', (tester) async {
      final container = await start(tester);

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await tester.pump(_felt);

      expect(asked, ['HapticFeedbackType.mediumImpact']);
      container.dispose();
    });

    testWidgets('one that did not is two', (tester) async {
      final container = await start(tester);

      channel.emitStatus(ConnectionStatus.failed);
      await tester.pump();
      await tester.pump(_felt);

      expect(asked, [
        'HapticFeedbackType.heavyImpact',
        'HapticFeedbackType.heavyImpact',
      ]);
      container.dispose();
    });

    testWidgets('the steps between are silent', (tester) async {
      final container = await start(tester);

      channel.emitStatus(ConnectionStatus.connecting);
      await tester.pump();
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      channel.emitStatus(ConnectionStatus.disconnecting);
      await tester.pump();
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump(_felt);

      expect(asked, ['HapticFeedbackType.mediumImpact']);
      container.dispose();
    });

    testWidgets('a pause that began is felt', (tester) async {
      final container = await start(tester);

      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 5),
      );
      await tester.pump();
      await tester.pump(_felt);

      expect(asked, ['HapticFeedbackType.mediumImpact']);
      container.dispose();
    });

    testWidgets('and its end is the beat of a session coming up', (
      tester,
    ) async {
      final container = await start(tester);

      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 5),
      );
      await tester.pump();
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await tester.pump(_felt);

      expect(asked, [
        'HapticFeedbackType.mediumImpact',
        'HapticFeedbackType.mediumImpact',
      ]);
      container.dispose();
    });

    testWidgets('with the switch off nothing is asked of the device', (
      tester,
    ) async {
      final container = await start(tester);
      await container
          .read(hapticsControllerProvider.notifier)
          .set(enabled: false);

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await tester.pump(_felt);

      expect(asked, isEmpty);
      container.dispose();
    });

    testWidgets('nor where there is nothing to buzz with', (tester) async {
      final container = await start(tester, supported: false);

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await tester.pump(_felt);

      expect(asked, isEmpty);
      expect(container.read(hapticsControllerProvider), isTrue);
      container.dispose();
    });
  });
}
