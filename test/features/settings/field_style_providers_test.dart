import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/field_style.dart';
import 'package:verqis_client/features/settings/field_style_providers.dart';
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

  group('the look of text fields', () {
    test('a new installation draws the plate', () {
      expect(container.read(fieldStyleControllerProvider), FieldStyle.plate);
    });

    test('the row look survives a restart of the container', () async {
      await container
          .read(fieldStyleControllerProvider.notifier)
          .set(FieldStyle.row);
      container.dispose();

      container = await build();
      expect(container.read(fieldStyleControllerProvider), FieldStyle.row);
    });

    test('the look is reset with the settings', () {
      expect(
        resettablePreferenceKeys.containsAll(fieldStylePreferenceKeys),
        isTrue,
      );
    });
  });
}
