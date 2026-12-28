// Not collected by `flutter test`: made-up README preview screens, no real
// server shows. Run `flutter test test/readme_preview.dart --update-goldens`,
// then `dart run tool/readme_preview.dart` to lay them into devices.
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';

import 'data/config/config_fixtures.dart';
import 'data/desktop/test_service.dart';
import 'data/storage/test_stores.dart';
import 'data/tunnel/fake_tunnel_channel.dart';

Future<void> _loadFonts() async {
  const fonts = <String, String>{
    'Inter': 'assets/fonts/InterVariable.ttf',
    'JetBrains Mono': 'assets/fonts/JetBrainsMono-Regular.ttf',
    'Lucide': 'assets/fonts/Lucide.ttf',
  };
  for (final MapEntry(key: family, value: path) in fonts.entries) {
    final bytes = File(path).readAsBytesSync();
    await (FontLoader(
      family,
    )..addFont(Future<ByteData>.value(ByteData.view(bytes.buffer)))).load();
  }
}

const Map<String, String> _servers = <String, String>{
  'Frankfurt': '203.0.113.10',
  'Helsinki': '203.0.113.24',
  'Tokyo': '203.0.113.57',
};

void main() {
  late ProviderContainer container;
  late FakeTunnelChannel channel;

  setUpAll(_loadFonts);

  setUp(() async {
    WidgetsApp.debugAllowBannerOverride = false;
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
    for (final MapEntry(key: name, value: host) in _servers.entries) {
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: name.toLowerCase(),
              json: amneziaServerJson(name: name, host: host),
            ),
          );
    }
  });

  tearDown(() async {
    WidgetsApp.debugAllowBannerOverride = true;
    container.dispose();
    await channel.dispose();
  });

  Future<void> shoot(
    WidgetTester tester, {
    required String name,
    required Size size,
    required ThemeMode theme,
    required AccentPreset accent,
  }) async {
    await container.read(themeModeControllerProvider.notifier).select(theme);
    await container
        .read(accentControllerProvider.notifier)
        .select(accent.settings);
    tester.platformDispatcher.localeTestValue = const Locale('en');
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
    channel.emitStatus(
      ConnectionStatus.connected,
      connectedFor: const Duration(hours: 1, minutes: 24, seconds: 9),
    );
    var received = 1843200000;
    var sent = 214500000;
    var bypassed = 96000000;
    for (var second = 0; second < 64; second++) {
      received += (2600000 + 1400000 * sin(second / 3)).round();
      sent += (240000 + 90000 * cos(second / 4)).round();
      bypassed += 120000;
      channel.emitStatistics(
        receivedBytes: received,
        sentBytes: sent,
        bypassReceivedBytes: bypassed,
        bypassSentBytes: bypassed ~/ 6,
      );
      await tester.pump(const Duration(seconds: 1));
    }
    await expectLater(
      find.byType(VerqisApp),
      matchesGoldenFile('../build/readme/$name.png'),
    );
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  }

  for (final theme in [ThemeMode.dark, ThemeMode.light]) {
    testWidgets('phone, ${theme.name}', (tester) async {
      await shoot(
        tester,
        name: 'phone-${theme.name}',
        size: const Size(390, 844),
        theme: theme,
        accent: AccentPreset.violet,
      );
    });
  }

  testWidgets('desktop', (tester) async {
    await shoot(
      tester,
      name: 'desktop',
      size: const Size(1180, 760),
      theme: ThemeMode.dark,
      accent: AccentPreset.neutral,
    );
  });
}
