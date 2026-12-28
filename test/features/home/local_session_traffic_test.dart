import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/local_session.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        localSessionSupportedProvider.overrideWithValue(true),
      ],
    );
  });

  /// Takes the session down, or the ring's animation leaves a timer pending.
  Future<void> lower(WidgetTester tester) async {
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> openHome(WidgetTester tester, {required bool local}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    if (local) {
      await container
          .read(serversControllerProvider.notifier)
          .activate(localSessionId);
      await tester.pumpAndSettle();
    }
    // Frames, not a settle: the ring never settles.
    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Finder totalRow(String prefix) => find.byWidgetPredicate(
    (widget) => widget is Text && (widget.data ?? '').startsWith(prefix),
  );

  testWidgets('the total is the traffic past the tunnel, and says so', (
    tester,
  ) async {
    await openHome(tester, local: true);

    channel.emitStatistics(
      receivedBytes: 0,
      sentBytes: 0,
      bypassReceivedBytes: 4096,
      bypassSentBytes: 2048,
    );
    await tester.pump();

    expect(totalRow(l10n.homeSessionBypass), findsOneWidget);
    expect(totalRow(l10n.homeSessionTotal), findsNothing);
    await lower(tester);
  });

  testWidgets('the rate follows the branch the session sends on', (
    tester,
  ) async {
    await openHome(tester, local: true);

    channel.emitStatistics(
      receivedBytes: 0,
      sentBytes: 0,
      bypassReceivedBytes: 1000,
      bypassSentBytes: 500,
    );
    await tester.pump();
    channel.emitStatistics(
      receivedBytes: 0,
      sentBytes: 0,
      bypassReceivedBytes: 3000,
      bypassSentBytes: 1500,
    );
    await tester.pump();

    final statistics = container.read(tunnelStatisticsControllerProvider);
    expect(statistics.receivedBytesPerSecond, 2000);
    expect(statistics.sentBytesPerSecond, 1000);
    await lower(tester);
  });

  testWidgets('the chart draws the traffic past the tunnel', (tester) async {
    await openHome(tester, local: true);

    for (final bytes in [1000, 3000]) {
      channel.emitStatistics(
        receivedBytes: 0,
        sentBytes: 0,
        bypassReceivedBytes: bytes,
        bypassSentBytes: bytes,
      );
      await tester.pump();
    }

    expect(container.read(trafficHistoryControllerProvider).rates, [0, 2000]);
    expect(find.text(l10n.homeNoTraffic), findsNothing);
    await lower(tester);
  });

  testWidgets('a session with a server keeps counting the tunnel', (
    tester,
  ) async {
    await openHome(tester, local: false);

    channel.emitStatistics(
      receivedBytes: 1000,
      sentBytes: 500,
      bypassReceivedBytes: 9,
      bypassSentBytes: 9,
    );
    await tester.pump();
    channel.emitStatistics(
      receivedBytes: 3000,
      sentBytes: 1500,
      bypassReceivedBytes: 9,
      bypassSentBytes: 9,
    );
    await tester.pump();

    final statistics = container.read(tunnelStatisticsControllerProvider);
    expect(statistics.receivedBytesPerSecond, 2000);
    expect(statistics.sentBytesPerSecond, 1000);
    await lower(tester);
  });
}
