import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/home_list_look.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/chosen_row.dart';
import '../../shared/widgets/private_text.dart';
import 'protocol_chip.dart';
import 'server_group_actions.dart';
import 'server_group_tile.dart';
import 'server_labels.dart';
import 'server_list_row.dart';
import 'server_menu.dart';
import 'server_row_parts.dart';

class DenseServerTile extends ConsumerWidget {
  const DenseServerTile({
    required this.server,
    required this.selected,
    required this.onTap,
    required this.look,
    this.indented = false,
    super.key,
  });

  final Server server;
  final bool selected;
  final VoidCallback onTap;
  final HomeListLook look;
  final bool indented;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final container = server.defaultContainer;
    final style = context.typography.body;
    return Semantics(
      selected: selected,
      child: AppMenuAnchor(
        entries: buildServerMenu(context: context, ref: ref, server: server),
        onTap: onTap,
        child: ChosenRow(
          on: selected,
          compact: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: indented ? spacing.xl : spacing.lg,
                end: spacing.lg,
              ),
              child: Row(
                children: [
                  ServerMarkIcon(
                    server: server,
                    size: AppIconSize.md,
                    color: context.colors.textSecondary,
                  ),
                  SizedBox(width: spacing.md),
                  Expanded(
                    child: PrivateText(
                      serverTitle(server, l10n),
                      category: ref.serverNamePrivacyOf(server),
                      style: selected
                          ? style.copyWith(
                              fontWeight: FontWeight.w600,
                              fontVariations: const [
                                FontVariation('wght', 600),
                              ],
                            )
                          : style,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (container != null) ...[
                    SizedBox(width: spacing.sm),
                    ProtocolChip(
                      label: protocolTag(container, l10n),
                      detail: protocolDetail(server, container, l10n),
                      width: look.protocolColumn ? TagColumn.of(context) : null,
                    ),
                  ],
                  SizedBox(width: spacing.md),
                  ServerPing(
                    serverId: server.id,
                    style: look.pingStyle,
                    tinted: look.tintedFigure,
                    compact: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A null [onTap] makes it a plain label that does not fold.
class DenseGroupHeading extends ConsumerWidget {
  const DenseGroupHeading({
    required this.group,
    required this.open,
    this.onTap,
    super.key,
  });

  final ServerGroup group;
  final bool open;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final spacing = context.spacing;
    final label = context.typography.label.copyWith(color: colors.textMuted);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: spacing.lg),
        child: Row(
          children: [
            if (onTap != null) ...[
              Icon(
                open ? AppIcons.collapse : AppIcons.expand,
                size: AppIconSize.sm,
                color: colors.textMuted,
              ),
              SizedBox(width: spacing.sm),
            ],
            Flexible(
              child: PrivateText(
                group.name,
                category: groupNamePrivacy(group),
                style: label.copyWith(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w600,
                  fontVariations: const [FontVariation('wght', 600)],
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            SizedBox(width: spacing.sm),
            Flexible(
              child: Text(
                groupCaption(context, group),
                style: label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
      ),
    );
    final tap = onTap;
    if (tap == null) return Semantics(header: true, child: row);
    return Semantics(
      expanded: open,
      child: AppMenuAnchor(
        entries: buildGroupMenu(context: context, ref: ref, group: group),
        onTap: tap,
        child: row,
      ),
    );
  }
}
