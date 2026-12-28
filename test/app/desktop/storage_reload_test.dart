import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/desktop/storage_reload.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/custom_font_providers.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../features/wait_for.dart';

void main() {
  late FakeService service;
  late ServiceClient client;
  late SharedPreferencesWithCache preferences;

  /// [fontBefore] is written by the console between the window's first
  /// reading and its subscription.
  Future<void> pumpWatch(WidgetTester tester, {String? fontBefore}) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    service = FakeService();
    client = ServiceClient(service.connect, const Duration(milliseconds: 10));
    addTearDown(client.dispose);
    await tester.runAsync(() async {
      preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      if (fontBefore != null) {
        await SharedPreferencesAsync().setString(customFontKey, fontBefore);
      }
      await client.statuses.firstWhere(
        (status) => status == ServiceStatus.ready,
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          serviceClientProvider.overrideWithValue(client),
        ],
        child: const StorageReloadWatch(child: SizedBox()),
      ),
    );
  }

  /// Written past the window's cache, as the console binary writes it.
  Future<void> writeFromTheConsole(String font) =>
      SharedPreferencesAsync().setString(customFontKey, font);

  Future<void> waitForFont(WidgetTester tester, String font) async {
    await waitFor(
      tester,
      () => preferences.getString(customFontKey) == font,
      reason: 'the font $font to be read',
    );
    expect(preferences.getString(customFontKey), font);
  }

  testWidgets('a reload the service relays is read', (tester) async {
    await pumpWatch(tester);
    await tester.runAsync(() => writeFromTheConsole('Inter'));

    service.notify(ServiceProtocol.notifyReload, const <String, Object?>{});

    await waitForFont(tester, 'Inter');
  });

  testWidgets('a setting the console wrote before the first subscription is '
      'read once it is there', (tester) async {
    await pumpWatch(tester, fontBefore: 'Inter');

    await waitForFont(tester, 'Inter');
  });

  // The service tells only the windows subscribed at that moment.
  testWidgets('a reload sent while the events connection was down is read '
      'once it is back', (tester) async {
    await pumpWatch(tester);
    final events = service.sockets.lastWhere((socket) => socket.subscribed);

    events.die();
    await tester.runAsync(() async {
      await client.statuses.firstWhere(
        (status) => status != ServiceStatus.ready,
      );
      await writeFromTheConsole('Inter');
      service.notify(ServiceProtocol.notifyReload, const <String, Object?>{});
    });

    await waitForFont(tester, 'Inter');
  });
}
