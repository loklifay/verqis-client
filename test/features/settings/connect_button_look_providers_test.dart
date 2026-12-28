import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/settings/connect_button_skin.dart';
import 'package:verqis_client/features/settings/connect_button_look_providers.dart';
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

  group('the look of the connect button', () {
    test('a new installation draws the ring without a picture', () {
      expect(
        container.read(connectButtonSkinControllerProvider),
        ConnectButtonSkin.ring,
      );
      expect(container.read(connectButtonPictureControllerProvider), isNull);
    });

    test('the skin and the picture survive a restart', () async {
      final picture = PictureIcon('a' * 64);
      await container
          .read(connectButtonSkinControllerProvider.notifier)
          .select(ConnectButtonSkin.ticks);
      await container
          .read(connectButtonPictureControllerProvider.notifier)
          .select(picture);
      container.dispose();

      container = await build();
      expect(
        container.read(connectButtonSkinControllerProvider),
        ConnectButtonSkin.ticks,
      );
      expect(container.read(connectButtonPictureControllerProvider), picture);
    });

    test('a picture taken off stays off', () async {
      final controller = container.read(
        connectButtonPictureControllerProvider.notifier,
      );
      await controller.select(PictureIcon('a' * 64));
      await controller.select(null);
      container.dispose();

      container = await build();
      expect(container.read(connectButtonPictureControllerProvider), isNull);
    });

    test('the look is reset with the settings and backed up', () {
      expect(
        resettablePreferenceKeys.containsAll(connectButtonLookPreferenceKeys),
        isTrue,
      );
      expect(
        lookPreferenceKeys.containsAll(connectButtonLookPreferenceKeys),
        isTrue,
      );
    });
  });
}
