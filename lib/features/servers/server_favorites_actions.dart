import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/haptics.dart';
import '../../domain/server/server_catalog.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_hold_fan.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/screen_bar.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_providers.dart';
import 'server_favorites.dart';
import 'server_list_look_providers.dart';

/// A press opens the remembered folder's favourites, or every group's, and
/// a second press leaves them. A hold fans the folders out, and a finger
/// resting on one until its ring fills has it remembered.
AppScreenAction favoritesAction(
  BuildContext context,
  WidgetRef ref, {
  required List<ServerGroup> folders,
  required FavoritesScope? open,
  required ValueChanged<FavoritesScope?> onOpen,
}) {
  final l10n = AppLocalizations.of(context);
  final stored = ref.watch(favoritesFolderControllerProvider);
  final remembered = folders.where((group) => group.id == stored).firstOrNull;
  final rememberer = ref.read(favoritesFolderControllerProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  String nameOf(ServerGroup group) =>
      PrivateText.textOf(ref, group.name, groupNamePrivacy(group));

  void rememberFolder(ServerGroup? group) {
    unawaited(rememberer.remember(group?.id));
    toasts.info(
      group == null
          ? l10n.serversFavoritesAllRemembered
          : l10n.serversFavoritesRemembered(nameOf(group)),
    );
  }

  void choose(ServerGroup? group, {required bool remember}) {
    onOpen(FavoritesScope(group?.id));
    if (remember) rememberFolder(group);
  }

  final current = switch (open?.groupId) {
    final String id => folders.where((group) => group.id == id).firstOrNull,
    null => null,
  };
  return AppScreenAction(
    icon: AppIcons.favorite,
    tooltip: switch (remembered) {
      final group? => l10n.serversFavoritesIn(nameOf(group)),
      null => l10n.serverShelfFavorites,
    },
    marked: open != null,
    onPressed: () {
      if (open != null) return onOpen(null);
      // A folder deleted since it was remembered is forgotten quietly.
      if (stored != null && remembered == null) {
        unawaited(rememberer.remember(null));
      }
      onOpen(FavoritesScope(remembered?.id));
    },
    fan: AppFan(
      menuLabel: l10n.serversFavoritesChoose,
      onRingFull: () => ref
          .read(hapticsControllerProvider.notifier)
          .play(AppHaptic.selection),
      choices: [
        AppFanChoice(
          label: l10n.serversFavoritesAllShort,
          icon: AppIcons.favorite,
          onChosen: ({required remember}) => choose(null, remember: remember),
        ),
        for (final group in folders)
          AppFanChoice(
            label: nameOf(group),
            icon: AppIcons.group,
            onChosen: ({required remember}) =>
                choose(group, remember: remember),
          ),
      ],
      menu: [
        AppMenuItem(
          label: l10n.serversFavoritesAll,
          icon: AppIcons.favorite,
          onSelected: () => onOpen(const FavoritesScope()),
        ),
        for (final group in folders)
          AppMenuItem(
            label: nameOf(group),
            icon: AppIcons.group,
            checked: group.id == remembered?.id,
            onSelected: () => onOpen(FavoritesScope(group.id)),
          ),
        if (remembered != null) ...[
          const AppMenuDivider(),
          AppMenuItem(
            label: l10n.serversFavoritesForget(nameOf(remembered)),
            icon: AppIcons.activeCard,
            onSelected: () => rememberFolder(null),
          ),
        ] else if (current != null) ...[
          const AppMenuDivider(),
          AppMenuItem(
            label: l10n.serversFavoritesRemember(nameOf(current)),
            icon: AppIcons.activeCard,
            onSelected: () => rememberFolder(current),
          ),
        ],
      ],
    ),
  );
}

/// Over the list while it shows favourites: whose, and the way back.
class FavoritesStrip extends ConsumerWidget {
  const FavoritesStrip({
    required this.folder,
    required this.onClose,
    super.key,
  });

  /// Null while every group's favourites are shown.
  final ServerGroup? folder;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final folder = this.folder;
    return Container(
      padding: EdgeInsetsDirectional.only(start: spacing.md),
      decoration: BoxDecoration(
        color: colors.surfaceSunken,
        borderRadius: context.radii.pillAll,
      ),
      child: Row(
        children: [
          Icon(
            AppIcons.favorite,
            size: AppIconSize.sm,
            color: colors.accentText,
          ),
          SizedBox(width: spacing.sm),
          Expanded(
            child: folder == null
                ? Text(
                    l10n.serversFavoritesAll,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.typography.label.copyWith(
                      color: colors.textPrimary,
                    ),
                  )
                : PrivateText(
                    l10n.serversFavoritesIn(folder.name),
                    category: groupNamePrivacy(folder),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.typography.label.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
          ),
          AppGlyphButton(
            icon: AppIcons.close,
            size: AppIconSize.sm,
            color: colors.textSecondary,
            tooltip: l10n.serversFavoritesClose,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}
