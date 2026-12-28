import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/settings_tiles_skin.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import 'settings_tiles.dart';
import 'settings_tiles_skin_providers.dart';

/// How the tiles over Settings are drawn, seen on a few of them.
class SettingsTilesLookScreen extends ConsumerWidget {
  const SettingsTilesLookScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final skin = ref.watch(settingsTilesSkinControllerProvider);
    final controller = ref.read(settingsTilesSkinControllerProvider.notifier);

    return AppScreen(
      title: l10n.settingsTilesLook,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSection(
            label: l10n.serverListPreview,
            child: SettingsTilesPreview(skin: skin),
          ),
          SizedBox(height: context.spacing.lg),
          AppSection(
            label: l10n.serverListSkin,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppChoiceList<SettingsTilesSkin>(
                choices: [
                  for (final choice in SettingsTilesSkin.values)
                    AppChoice(value: choice, title: _skinName(choice, l10n)),
                ],
                value: skin,
                onChanged: (choice) => unawaited(controller.set(choice)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _skinName(SettingsTilesSkin skin, AppLocalizations l10n) =>
    switch (skin) {
      SettingsTilesSkin.disc => l10n.settingsTilesSkinDisc,
      SettingsTilesSkin.tone => l10n.settingsTilesSkinTone,
      SettingsTilesSkin.chosen => l10n.settingsTilesSkinChosen,
      SettingsTilesSkin.figures => l10n.settingsTilesSkinFigures,
      SettingsTilesSkin.icons => l10n.settingsTilesSkinIcons,
      SettingsTilesSkin.wells => l10n.settingsTilesSkinWells,
      SettingsTilesSkin.panel => l10n.settingsTilesSkinPanel,
    };
