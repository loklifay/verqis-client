import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/settings_tiles_skin.dart';
import 'package:verqis_client/features/settings/settings_tiles_skin_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late ProviderContainer container;

  Future<ProviderContainer> build() async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    container = await build();
  });

  tearDown(() => container.dispose());

  group('the skin of the tiles over Settings', () {
    test('a new installation draws the panel', () {
      expect(
        container.read(settingsTilesSkinControllerProvider),
        SettingsTilesSkin.panel,
      );
    });

    test('the wells survive a restart of the container', () async {
      await container
          .read(settingsTilesSkinControllerProvider.notifier)
          .set(SettingsTilesSkin.wells);
      container.dispose();

      container = await build();
      expect(
        container.read(settingsTilesSkinControllerProvider),
        SettingsTilesSkin.wells,
      );
    });

    test('the skin is reset with the settings and kept with the look', () {
      expect(
        resettablePreferenceKeys.containsAll(settingsTilesSkinPreferenceKeys),
        isTrue,
      );
      expect(
        lookPreferenceKeys.containsAll(settingsTilesSkinPreferenceKeys),
        isTrue,
      );
    });
  });
}
