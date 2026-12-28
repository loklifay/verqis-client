import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// The app opened on [route] over empty stores, in a window tall enough to
/// build the whole screen.
Future<ProviderContainer> pumpScreen(
  WidgetTester tester,
  String route, {
  Size window = const Size(400, 2400),
  List<Override> overrides = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = window;
  addTearDown(tester.view.reset);
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final channel = FakeTunnelChannel();
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      ...TestService(channel: channel, status: null).overrides,
      ...TestStores().overrides,
      ...overrides,
    ],
  );
  addTearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const VerqisApp()),
  );
  await tester.pumpAndSettle();
  container.read(routerProvider).go(route);
  await tester.pumpAndSettle();
  return container;
}
