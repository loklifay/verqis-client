import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/features/protocols/awg_sets_providers.dart';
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
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.awgGenerator);
    await tester.pumpAndSettle();
  }

  List<String> kept() => [
    ...?container
        .read(savedAwgSetsControllerProvider)
        .value
        ?.sets
        .map((set) => set.name),
  ];

  testWidgets('the stage shows the set it generated', (tester) async {
    await open(tester);

    expect(find.text('The set'), findsOneWidget);
    expect(find.textContaining('AmneziaWG'), findsWidgets);
    expect(find.text(ConfigKeys.junkPacketCount), findsWidgets);
  });

  testWidgets('a deleted set goes at once and comes back in its place', (
    tester,
  ) async {
    final sets = container.read(savedAwgSetsControllerProvider.notifier);
    await container.read(savedAwgSetsControllerProvider.future);
    await sets.save('Work', const {ConfigKeys.junkPacketCount: '3'});
    await sets.save('Home', const {ConfigKeys.junkPacketCount: '4'});
    await open(tester);

    expect(kept(), ['Home', 'Work']);
    await tester.ensureVisible(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(kept(), ['Work']);
    expect(find.text('The set is deleted'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Undo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(kept(), ['Home', 'Work']);
  });
}
