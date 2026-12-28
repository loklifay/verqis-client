import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/features/settings/appearance_screen.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/settings/settings_screen.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../data/desktop/test_service.dart';
import '../data/storage/test_stores.dart';
import '../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations arabic;

  setUpAll(() async {
    arabic = await AppLocalizations.delegate.load(const Locale('ar'));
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
        ...TestStores().overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
      ],
    );
    await container
        .read(languageControllerProvider.notifier)
        .select(AppLanguage.arabic);
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpMirrored(WidgetTester tester, {required Size size}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();

    expect(
      Directionality.of(tester.element(find.byType(Scaffold).first)),
      TextDirection.rtl,
      reason: 'the locale did not reach the widget tree',
    );
  }

  testWidgets('the main screens hold up in a mirrored layout', (tester) async {
    await pumpMirrored(tester, size: const Size(360, 800));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byIcon(AppIcons.settings).first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text(arabic.screenAppearance),
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(find.text(arabic.screenAppearance));
    await tester.pump();
    await tester.tap(find.text(arabic.screenAppearance));
    await tester.pumpAndSettle();
    expect(find.byType(AppearanceScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the screens with rules, logs and sharing hold up too', (
    tester,
  ) async {
    await pumpMirrored(tester, size: const Size(360, 800));

    for (final route in const [
      AppRoutes.splitTunneling,
      AppRoutes.siteSplitTunneling,
      AppRoutes.controlNames,
      AppRoutes.killSwitch,
      AppRoutes.logging,
      AppRoutes.application,
      AppRoutes.share,
      AppRoutes.backup,
    ]) {
      container.read(routerProvider).go(route);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: route);
    }
  });

  testWidgets('the desktop panel opens on the leading edge', (tester) async {
    await pumpMirrored(tester, size: const Size(1280, 900));

    container.read(routerProvider).go(AppRoutes.application);
    await tester.pumpAndSettle();

    await tester.tap(find.text(arabic.settingsApplicationLanguage));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text(arabic.languageTitle)).dx,
      lessThan(tester.view.physicalSize.width / 2),
      reason: 'the panel stayed on the right in a right-to-left layout',
    );
    expect(tester.takeException(), isNull);
  });
}
