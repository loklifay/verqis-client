import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/navigation_tabs.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late ProviderContainer container;
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestStores().overrides,
        ...TestService(channel: channel).overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  List<AppTab?> places() =>
      container.read(navigationTabsControllerProvider).places;

  Future<void> pumpAppearance(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 2800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.appearance);
    await tester.pumpAndSettle();
  }

  Finder place(String label) => find.bySemanticsLabel(label);

  Future<void> open(WidgetTester tester, String label) async {
    await tester.ensureVisible(place(label));
    await tester.pumpAndSettle();
    await tester.tap(place(label));
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String title) async {
    await tester.tap(find.text(title).last);
    await tester.pumpAndSettle();
  }

  testWidgets('an empty place takes the tab chosen for it', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpAppearance(tester);

    await open(tester, l10n.appearanceNavigationPlaceEmpty(3));
    await choose(tester, l10n.screenDiagnostics);

    expect(places(), [AppTab.share, null, AppTab.diagnostics]);
    semantics.dispose();
  });

  testWidgets('a placed tab is replaced, moved and taken off from its sheet', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpAppearance(tester);
    final share = l10n.appearanceNavigationPlaceOf(l10n.screenShare, 1);

    expect(find.text(l10n.appearanceNavigationTowardsHome), findsNothing);
    await open(tester, share);
    expect(find.text(l10n.appearanceNavigationTowardsHome), findsNothing);
    await choose(tester, l10n.appearanceNavigationTowardsSettings);
    expect(places(), [null, AppTab.share, null]);

    await open(tester, l10n.appearanceNavigationPlaceOf(l10n.screenShare, 2));
    await choose(tester, l10n.screenServers);
    expect(places(), [null, AppTab.servers, null]);

    await open(tester, l10n.appearanceNavigationPlaceOf(l10n.screenServers, 2));
    await choose(tester, l10n.appearanceNavigationRemove);
    expect(places(), [null, null, null]);
    semantics.dispose();
  });

  testWidgets('a held tab is carried to another place', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpAppearance(tester);
    final share = place(l10n.appearanceNavigationPlaceOf(l10n.screenShare, 1));
    await tester.ensureVisible(share);
    await tester.pumpAndSettle();

    final from = tester.getCenter(share);
    final gesture = await tester.startGesture(from);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(kMinInteractiveDimension, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(kMinInteractiveDimension, 0));
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(places(), [null, null, AppTab.share]);
    expect(find.text(l10n.appearanceNavigation), findsOneWidget);
    semantics.dispose();
  });
}
