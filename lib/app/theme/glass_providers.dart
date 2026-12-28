import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/settings/preference_writes.dart';
import '../../domain/settings/glass_look.dart';
import 'app_themes.dart';
import 'theme_providers.dart';
import 'look_preferences.dart';

part 'glass_providers.g.dart';

const String _recipeKey = 'glass.recipe';
const String _edgesKey = 'glass.edges';
const String _edgePartsKey = 'glass.edgeParts';

/// Chosen among the skins, so a reset of the settings takes them.
const Set<String> glassLookPreferenceKeys = <String>{
  _recipeKey,
  _edgesKey,
  _edgePartsKey,
};

/// The glass the built-in glass themes wear, a custom theme keeps its own.
@Riverpod(keepAlive: true)
class GlassLookController extends _$GlassLookController {
  @override
  GlassLook build() {
    final preferences = ref.watch(lookPreferencesProvider);
    const defaults = GlassLook();
    return GlassLook(
      recipe: preferences.named(
        GlassRecipe.values,
        _recipeKey,
        defaults.recipe,
      ),
      edges: switch (preferences.getStringList(_edgePartsKey)) {
        final List<String> names => glassPartsFrom(names),
        null => glassPartsFrom(preferences.getBool(_edgesKey)),
      },
    );
  }

  Future<void> setRecipe(GlassRecipe recipe) {
    state = state.withRecipe(recipe);
    return ref
        .read(sharedPreferencesProvider)
        .persistString(_recipeKey, recipe.name);
  }

  /// On the glass [slot] wears: a custom theme keeps its own, a built-in
  /// takes the shared one.
  Future<void> setWornEdge(
    Brightness slot,
    GlassPart part, {
    required bool on,
  }) async {
    final chosen = ref.read(themeSlotControllerProvider(slot));
    for (final theme in ref.read(customThemesControllerProvider)) {
      if (theme.id != chosen || theme.brightness != slot) continue;
      final glass = theme.glass;
      if (glass == null) return;
      await ref
          .read(customThemesControllerProvider.notifier)
          .save(theme.withGlass(glass.withEdge(part, on: on)));
      return;
    }
    await setEdge(part, on: on);
  }

  Future<void> setEdge(GlassPart part, {required bool on}) {
    state = state.withEdge(part, on: on);
    return ref.read(sharedPreferencesProvider).persistStringList(
      _edgePartsKey,
      [for (final part in state.edges) part.name],
    );
  }
}

/// Null while the theme a brightness wears has solid surfaces.
@Riverpod(keepAlive: true)
GlassLook? themeGlass(Ref ref, Brightness slot) => resolveSlotGlass(
  slot: slot,
  chosen: ref.watch(themeSlotControllerProvider(slot)),
  custom: ref.watch(customThemesControllerProvider),
  shared: ref.watch(glassLookControllerProvider),
);
