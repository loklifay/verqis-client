import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
  });

  tearDown(() => channel.dispose());

  Future<ProviderContainer> start(WidgetTester tester) async {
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
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pump();
    return container;
  }

  testWidgets('the haze flares as a session comes up and goes down', (
    tester,
  ) async {
    final container = await start(tester);
    expect(container.read(backdropFlashControllerProvider), isNull);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    final rose = container.read(backdropFlashControllerProvider);
    expect(rose, isNotNull);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
    expect(container.read(backdropFlashControllerProvider), isNot(rose));
  });
}
