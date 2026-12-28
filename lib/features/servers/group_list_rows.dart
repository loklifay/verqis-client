import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/settings/server_list_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/chosen_row.dart';
import '../../shared/widgets/private_text.dart';
import 'server_group_actions.dart';
import 'server_group_tile.dart';
import 'server_list_look_providers.dart';
import 'server_menu.dart';
import 'subscription_card.dart';

/// Marked as the chosen row while it is closed over the active server.
class FolderListRow extends ConsumerWidget {
  const FolderListRow({
    required this.group,
    required this.open,
    required this.holdsActive,
    required this.onToggle,
    this.grip,
    this.onMove,
    super.key,
  });

  final ServerGroup group;
  final bool open;
  final bool holdsActive;
  final VoidCallback onToggle;
  final Widget? grip;
  final ServerMoves? onMove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = ref.watch(serverListLookControllerProvider);
    final l10n = AppLocalizations.of(context);
    final compact = look.skin == ServerListSkin.compact;
    final colors = context.colors;
    final spacing = context.spacing;
    final count = group.serverIds.length;
    final name = PrivateText(
      group.name,
      category: groupNamePrivacy(group),
      style: context.typography.body,
      overflow: TextOverflow.ellipsis,
    );
    final caption = context.typography.label.copyWith(
      color: compact ? colors.textMuted : colors.textSecondary,
    );
    return Semantics(
      expanded: open,
      child: _Anchored(
        group: group,
        onTap: onToggle,
        onMove: onMove,
        child: ChosenRow(
          on: holdsActive && !open,
          compact: compact,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: compact ? 0 : spacing.sm + spacing.xs / 2,
              ),
              child: Row(
                children: [
                  grip ?? SizedBox(width: spacing.sm),
                  if (compact)
                    _GroupIcon(group: group, size: AppIconSize.lg)
                  else
                    GroupMark(group: group, extent: _plateExtent(context)),
                  SizedBox(width: spacing.md),
                  Expanded(
                    child: compact
                        ? Row(
                            children: [
                              Flexible(child: name),
                              SizedBox(width: spacing.sm),
                              Text('$count', style: caption),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              name,
                              SizedBox(height: spacing.xs),
                              Text(
                                l10n.serverGroupCount(count),
                                style: caption,
                              ),
                            ],
                          ),
                  ),
                  _End(icon: open ? AppIcons.collapse : AppIcons.expand),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A subscription or Premium of the server list: it keeps a screen of its
/// own, and the row carries how much of its traffic is spent.
class ManagedGroupListRow extends ConsumerWidget {
  const ManagedGroupListRow({
    required this.group,
    required this.holdsActive,
    required this.onTap,
    this.grip,
    this.onMove,
    super.key,
  });

  final ServerGroup group;
  final bool holdsActive;
  final VoidCallback onTap;
  final Widget? grip;
  final ServerMoves? onMove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = ref.watch(serverListLookControllerProvider);
    final l10n = AppLocalizations.of(context);
    final compact = look.skin == ServerListSkin.compact;
    final colors = context.colors;
    final spacing = context.spacing;
    final usage = group.subscription?.arrival.usage;
    final total = usage?.total;
    final share = usage != null && total != null && total > 0
        ? (usage.used / total).clamp(0, 1).toDouble()
        : null;
    final caption = usage == null
        ? l10n.serverGroupCount(group.serverIds.length)
        : [
            if (!compact) l10n.serverGroupCount(group.serverIds.length),
            usageText(
              l10n,
              usage,
              DateFormat.yMd(Localizations.localeOf(context).toString()),
            ),
          ].join(' · ');
    final bar = look.usageBar && share != null
        ? AppProgress(value: share)
        : null;
    final captionStyle = context.typography.label.copyWith(
      color: compact ? colors.textMuted : colors.textSecondary,
    );
    final name = PrivateText(
      group.name,
      category: groupNamePrivacy(group),
      style: context.typography.body,
      overflow: TextOverflow.ellipsis,
    );

    final Widget text = compact
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(child: name),
                  SizedBox(width: spacing.sm),
                  Expanded(
                    child: Text(
                      caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: captionStyle,
                    ),
                  ),
                ],
              ),
              if (bar != null) ...[SizedBox(height: spacing.xs), bar],
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              name,
              SizedBox(height: spacing.xs),
              Text(
                caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: captionStyle,
              ),
              if (bar != null) ...[SizedBox(height: spacing.sm), bar],
            ],
          );

    return _Anchored(
      group: group,
      onTap: onTap,
      onMove: onMove,
      child: ChosenRow(
        on: holdsActive,
        compact: compact,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: compact ? spacing.xs : spacing.sm + spacing.xs / 2,
            ),
            child: Row(
              children: [
                grip ?? SizedBox(width: spacing.sm),
                if (compact)
                  _GroupIcon(group: group, size: AppIconSize.lg)
                else
                  GroupMark(group: group, extent: _plateExtent(context)),
                SizedBox(width: spacing.md),
                Expanded(child: text),
                _End(icon: AppIcons.forwardOf(Directionality.of(context))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

double _plateExtent(BuildContext context) =>
    AppIconSize.lg + context.spacing.sm * 2;

/// The row's menu, its press, and the dim of a hidden group.
class _Anchored extends ConsumerWidget {
  const _Anchored({
    required this.group,
    required this.onTap,
    required this.onMove,
    required this.child,
  });

  final ServerGroup group;
  final VoidCallback onTap;
  final ServerMoves? onMove;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppMenuAnchor(
    entries: buildGroupMenu(
      context: context,
      ref: ref,
      group: group,
      moves: onMove,
    ),
    onTap: onTap,
    child: Opacity(
      opacity: group.hidden ? controlDisabledOpacity : 1,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: context.spacing.xs),
        child: child,
      ),
    ),
  );
}

class _GroupIcon extends StatelessWidget {
  const _GroupIcon({required this.group, required this.size});

  final ServerGroup group;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: GroupMark(group: group, extent: size, bare: true),
  );
}

class _End extends StatelessWidget {
  const _End({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: AppIconSize.sm + context.spacing.lg * 2,
    child: Icon(icon, size: AppIconSize.md, color: context.colors.textMuted),
  );
}
