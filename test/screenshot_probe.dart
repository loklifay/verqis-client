// Not collected by `flutter test`: run it explicitly with
// `flutter test test/screenshot_probe.dart --update-goldens` to refresh
// build/screenshots.
import 'dart:io';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import 'data/desktop/test_service.dart';
import 'data/tunnel/fake_tunnel_channel.dart';
import 'data/config/config_fixtures.dart';

import 'data/storage/test_stores.dart';

/// The families `pubspec.yaml` declares. Loading the icons under the package's
/// own family name leaves every icon an empty box.
Future<void> _loadFonts() async {
  final fonts = <String, String>{
    'Inter': 'assets/fonts/InterVariable.ttf',
    'JetBrains Mono': 'assets/fonts/JetBrainsMono-Regular.ttf',
    'Lucide': 'assets/fonts/Lucide.ttf',
  };
  for (final entry in fonts.entries) {
    final file = File(entry.value);
    if (!file.existsSync()) {
      throw StateError('font missing: ${entry.value}');
    }
    final bytes = file.readAsBytesSync();
    final loader = FontLoader(entry.key)
      ..addFont(Future<ByteData>.value(ByteData.view(bytes.buffer)));
    await loader.load();
  }
}

void main() {
  late ProviderContainer container;
  late FakeTunnelChannel channel;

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
        ...TestStores().overrides,
        ...TestService(channel: channel).overrides,
      ],
    );
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: 'a',
            json: amneziaServerJson(name: 'Амстердам'),
          ),
        );
    await _loadFonts();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pump(WidgetTester tester, Size size) async {
    tester.platformDispatcher.localeTestValue = const Locale('ru');
    tester.platformDispatcher.localesTestValue = const [Locale('ru')];
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = size * 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('home, dark', (tester) async {
    await container
        .read(themeModeControllerProvider.notifier)
        .select(ThemeMode.dark);
    await pump(tester, const Size(400, 900));
    await expectLater(
      find.byType(VerqisApp),
      matchesGoldenFile('../build/screenshots/home-dark.png'),
    );
  });

  testWidgets('home, light', (tester) async {
    await container
        .read(themeModeControllerProvider.notifier)
        .select(ThemeMode.light);
    await pump(tester, const Size(400, 900));
    await expectLater(
      find.byType(VerqisApp),
      matchesGoldenFile('../build/screenshots/home-light.png'),
    );
  });

  testWidgets('appearance, dark', (tester) async {
    await container
        .read(themeModeControllerProvider.notifier)
        .select(ThemeMode.dark);
    await container
        .read(accentControllerProvider.notifier)
        .select(AccentPreset.blue.settings);
    await pump(tester, const Size(400, 1100));
    await tester.tap(find.byIcon(AppIcons.settings).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Оформление'));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(VerqisApp),
      matchesGoldenFile('../build/screenshots/appearance-dark.png'),
    );
  });

  testWidgets('server details, dark', (tester) async {
    await container
        .read(themeModeControllerProvider.notifier)
        .select(ThemeMode.dark);
    await pump(tester, const Size(400, 900));
    container.read(routerProvider).go('${AppRoutes.serverDetails}?id=a');
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(VerqisApp),
      matchesGoldenFile('../build/screenshots/server-details-dark.png'),
    );
  });

  testWidgets('desktop layout', (tester) async {
    await container
        .read(themeModeControllerProvider.notifier)
        .select(ThemeMode.dark);
    await container
        .read(accentControllerProvider.notifier)
        .select(AccentPreset.green.settings);
    await pump(tester, const Size(1200, 820));
    await expectLater(
      find.byType(VerqisApp),
      matchesGoldenFile('../build/screenshots/desktop-dark.png'),
    );
  });
}
