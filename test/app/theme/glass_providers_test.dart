import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/glass_providers.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/domain/settings/glass_look.dart';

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

  group('the glass of the built-in Glass themes', () {
    test(
      'the recipe and the edges survive a restart of the container',
      () async {
        final look = container.read(glassLookControllerProvider.notifier);
        await look.setRecipe(GlassRecipe.acrylic);
        await look.setEdge(GlassPart.cards, on: false);
        container.dispose();

        container = await build();
        expect(
          container.read(glassLookControllerProvider),
          const GlassLook(
            recipe: GlassRecipe.acrylic,
            edges: {
              GlassPart.bars,
              GlassPart.overlays,
              GlassPart.toasts,
              GlassPart.homeList,
            },
          ),
        );
      },
    );

    test('edges switched off before parts stay off everywhere', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({'glass.edges': false});
      container.dispose();

      container = await build();
      expect(container.read(glassLookControllerProvider).edges, isEmpty);
    });

    test(
      'a custom glass theme keeps its own edge, a built-in the shared',
      () async {
        final themes = container.read(customThemesControllerProvider.notifier);
        final own = CustomTheme(
          id: themes.freshId(),
          name: 'Own',
          colors: AppColors.oled,
          glass: const GlassLook(edges: {}),
        );
        await themes.save(own);
        await container
            .read(themeSlotControllerProvider(Brightness.dark).notifier)
            .select(own.id);
        final glass = container.read(glassLookControllerProvider.notifier);

        await glass.setWornEdge(Brightness.dark, GlassPart.homeList, on: true);
        expect(container.read(themeGlassProvider(Brightness.dark))?.edges, {
          GlassPart.homeList,
        });
        expect(container.read(glassLookControllerProvider), const GlassLook());

        await container
            .read(themeSlotControllerProvider(Brightness.dark).notifier)
            .select(BuiltInTheme.glassBlack.name);
        await glass.setWornEdge(Brightness.dark, GlassPart.homeList, on: false);
        expect(
          container.read(glassLookControllerProvider).rims(GlassPart.homeList),
          isFalse,
        );
      },
    );

    test('is reset with the settings', () {
      expect(
        resettablePreferenceKeys.containsAll(glassLookPreferenceKeys),
        isTrue,
      );
    });
  });

  group('the glass a slot wears', () {
    test('none until a glass theme is put on', () async {
      expect(container.read(themeGlassProvider(Brightness.dark)), isNull);

      await container
          .read(themeSlotControllerProvider(Brightness.dark).notifier)
          .select(BuiltInTheme.glassBlack.name);

      expect(
        container.read(themeGlassProvider(Brightness.dark)),
        const GlassLook(),
      );
      expect(container.read(themeGlassProvider(Brightness.light)), isNull);
    });

    test('follows a new recipe at once', () async {
      await container
          .read(themeSlotControllerProvider(Brightness.light).notifier)
          .select(BuiltInTheme.glassLight.name);
      await container
          .read(glassLookControllerProvider.notifier)
          .setRecipe(GlassRecipe.liquid);

      expect(
        container.read(themeGlassProvider(Brightness.light))?.recipe,
        GlassRecipe.liquid,
      );
    });
  });
}
