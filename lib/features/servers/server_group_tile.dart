import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/private_text.dart';
import 'catalog_rows.dart';
import 'server_group_actions.dart';
import '../icons/chosen_icon_view.dart';
import 'subscription_card.dart';

class CatalogGroupTile extends StatelessWidget {
  const CatalogGroupTile({
    required this.row,
    required this.holdsActive,
    required this.onTap,
    super.key,
  });

  final CatalogGroupRow row;
  final bool holdsActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    expanded: row.open,
    child: _GroupTile(
      group: row.group,
      holdsActive: holdsActive,
      onTap: onTap,
      trailing: Icon(
        row.open ? AppIcons.collapse : AppIcons.expand,
        size: AppIconSize.md,
        color: context.colors.textMuted,
      ),
    ),
  );
}

class _GroupTile extends ConsumerWidget {
  const _GroupTile({
    required this.group,
    required this.holdsActive,
    required this.onTap,
    this.trailing,
  });

  final ServerGroup group;

  /// Marked like a selected server: the session runs through it.
  final bool holdsActive;

  final VoidCallback onTap;

  /// The forward chevron when null.
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spacing = context.spacing;
    final colors = context.colors;
    final aside = group.hidden && !holdsActive;

    return AppMenuAnchor(
      entries: buildGroupMenu(context: context, ref: ref, group: group),
      onTap: onTap,
      child: Opacity(
        opacity: aside ? controlDisabledOpacity : 1,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: spacing.lg,
            vertical: spacing.md,
          ),
          child: Row(
            children: [
              GroupMark(group: group, selected: holdsActive),
              SizedBox(width: spacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PrivateText(
                      group.name,
                      category: groupNamePrivacy(group),
                      style: context.typography.body,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: spacing.xs),
                    Text(
                      groupCaption(context, group),
                      style: context.typography.label.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: spacing.sm),
              trailing ??
                  Icon(
                    AppIcons.forwardOf(Directionality.of(context)),
                    size: AppIconSize.md,
                    color: colors.textMuted,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What a group row says under its name: how much of a subscription is spent,
/// or how many servers a folder holds.
String groupCaption(BuildContext context, ServerGroup group) {
  final l10n = AppLocalizations.of(context);
  final usage = group.subscription?.arrival.usage;
  if (usage == null) return l10n.serverGroupCount(group.serverIds.length);
  final locale = Localizations.localeOf(context).toString();
  return usageText(l10n, usage, DateFormat.yMd(locale));
}

/// [bare] draws the icon alone.
class GroupMark extends StatelessWidget {
  const GroupMark({
    required this.group,
    this.selected = false,
    this.extent,
    this.bare = false,
    super.key,
  });

  final ServerGroup group;
  final bool selected;
  final double? extent;
  final bool bare;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = selected ? colors.onAccent : colors.textSecondary;
    final side = extent ?? AppIconSize.md + context.spacing.sm * 2;
    final size = bare ? side : side - context.spacing.sm * 2;
    final icon = group.icon;
    final glyph = icon == null
        ? Icon(
            group.isManaged ? AppIcons.subscription : AppIcons.group,
            size: size,
            color: foreground,
          )
        : ChosenIconView(icon: icon, size: size, color: foreground);
    if (bare) return glyph;
    return SizedBox.square(
      dimension: side,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? colors.accent : colors.surfaceSunken,
          borderRadius: context.radii.smAll,
        ),
        child: Center(child: glyph),
      ),
    );
  }
}
