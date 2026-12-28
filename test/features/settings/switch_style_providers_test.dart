import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/switch_style.dart';
import 'package:verqis_client/features/settings/switch_style_providers.dart';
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

  group('the look of switches', () {
    test('a new installation draws the rocker key', () {
      final style = container.read(switchStyleControllerProvider);
      expect(style.skin, SwitchSkin.rocker);
      expect(style.look, SwitchLook.rockerPreset);
    });

    test('the round look survives a restart of the container', () async {
      await container
          .read(switchStyleControllerProvider.notifier)
          .setSkin(SwitchSkin.round);
      container.dispose();

      container = await build();
      expect(
        container.read(switchStyleControllerProvider).look,
        SwitchLook.roundPreset,
      );
    });

    test('a change to a skin makes it the user\'s own, and a restart '
        'keeps it', () async {
      final style = container.read(switchStyleControllerProvider.notifier);
      await style.setSkin(SwitchSkin.segments);
      await style.edit(
        (look) =>
            look.copyWith(shape: SwitchShape.round, filled: true, glow: true),
      );
      final own = SwitchLook.segmentsPreset.copyWith(
        shape: SwitchShape.round,
        filled: true,
        glow: true,
      );
      expect(
        container.read(switchStyleControllerProvider),
        SwitchStyle(skin: SwitchSkin.custom, custom: own),
      );
      container.dispose();

      container = await build();
      expect(
        container.read(switchStyleControllerProvider),
        SwitchStyle(skin: SwitchSkin.custom, custom: own),
      );
    });

    test(
      'a skin worn for a while leaves the own look to come back to',
      () async {
        final style = container.read(switchStyleControllerProvider.notifier);
        await style.edit((look) => look.copyWith(track: SwitchTrack.thin));
        final own = container.read(switchStyleControllerProvider).custom;

        await style.setSkin(SwitchSkin.outline);
        expect(
          container.read(switchStyleControllerProvider).look,
          SwitchLook.outlinePreset,
        );
        await style.setSkin(SwitchSkin.custom);
        expect(container.read(switchStyleControllerProvider).look, own);
      },
    );

    test('the look is reset with the settings', () {
      expect(
        resettablePreferenceKeys.containsAll(switchStylePreferenceKeys),
        isTrue,
      );
    });
  });
}
