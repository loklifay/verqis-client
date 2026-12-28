import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/app_themes.dart';
import '../../app/theme/custom_font_providers.dart';
import '../../app/theme/glass_providers.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import 'glass_controls.dart';

/// The glass the built-in Glass themes wear, seen on the Glass theme of the
/// brightness on screen.
class GlassLookScreen extends ConsumerWidget {
  const GlassLookScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final look = ref.watch(glassLookControllerProvider);
    final controller = ref.read(glassLookControllerProvider.notifier);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final theme = dark ? BuiltInTheme.glassBlack : BuiltInTheme.glassLight;

    return AppScreen(
      title: l10n.appearanceThemeGlass,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          AppSection(
            label: l10n.serverListPreview,
            child: GlassPreview(
              palette: builtInPalette(
                theme,
                ref.watch(accentControllerProvider),
              ),
              glass: look,
              fontFamily:
                  ref.watch(customFontControllerProvider).value?.family ??
                  appFontFamily,
            ),
          ),
          AppSection(
            label: l10n.glassRecipe,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: GlassRecipeChoice(
                value: look.recipe,
                onChanged: (recipe) => unawaited(controller.setRecipe(recipe)),
              ),
            ),
          ),
          AppSection(
            label: l10n.glassEdges,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: GlassEdgesChoice(
                value: look.edges,
                onChanged: (part, on) =>
                    unawaited(controller.setEdge(part, on: on)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
