import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/settings/server_list_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/chosen_row.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/text_measure.dart';
import 'liveness_marks.dart';
import 'protocol_chip.dart';
import 'server_labels.dart';
import 'server_list_look_providers.dart';
import 'server_menu.dart';
import 'server_row_parts.dart';
import 'service_mark_view.dart';

/// The screen's column without its reading inset: rows carry their own,
/// nearer the edge.
EdgeInsets rowsPadding(BuildContext context, EdgeInsets column) {
  final inset = context.spacing.lg;
  return EdgeInsets.fromLTRB(
    math.max(0, column.left - inset),
    column.top,
    math.max(0, column.right - inset),
    column.bottom,
  );
}

/// What the compact skin lines its protocol chips up by: the widest of
/// [labels] as a chip draws it.
double tagColumnWidth(BuildContext context, Iterable<String> labels) {
  final spacing = context.spacing;
  final style = context.typography.label;
  var widest = 0.0;
  for (final label in labels) {
    final width = lineWidthOf(context, label, style);
    if (width > widest) widest = width;
  }
  return widest + spacing.sm + spacing.xs * 2 + AppIconSize.sm * 0.7;
}

class TagColumn extends InheritedWidget {
  const TagColumn({required this.width, required super.child, super.key});

  final double width;

  static double? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TagColumn>()?.width;

  @override
  bool updateShouldNotify(TagColumn oldWidget) => oldWidget.width != width;
}

class ServerListRow extends ConsumerWidget {
  const ServerListRow({
    required this.server,
    required this.selected,
    required this.onTap,
    this.onSettings,
    this.grip,
    this.indented = false,
    this.title,
    this.favorite,
    this.group,
    this.onMove,
    this.onSelect,
    this.picked,
    this.framed = false,
    super.key,
  });

  final Server server;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onSettings;

  /// The drag handle at the row's start, a narrow inset without it.
  final Widget? grip;

  /// Under an open folder.
  final bool indented;

  /// In place of the server's own name, as a subscription's view shows it.
  final String? title;

  /// The star that keeps the server in its group's favourites, none without it.
  final ({bool on, VoidCallback onToggle})? favorite;

  /// Named in the caption where the list no longer shows the group.
  final ServerGroup? group;

  /// Offered in the menu, for whoever cannot drag.
  final ServerMoves? onMove;

  /// Starts picking servers out with this one, offered in the menu.
  final VoidCallback? onSelect;

  /// Null outside picking out, where the row shows its star and settings
  /// instead of a tick.
  final bool? picked;

  /// On a card of its own, which is mark enough: no inset, no chosen fill.
  final bool framed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = ref.watch(serverListLookControllerProvider);
    final aside = server.hidden && !selected;
    final compact = look.skin == ServerListSkin.compact;
    return Semantics(
      selected: selected,
      child: AppMenuAnchor(
        entries: buildServerMenu(
          context: context,
          ref: ref,
          server: server,
          moves: onMove,
          onSelect: onSelect,
        ),
        onTap: onTap,
        child: Opacity(
          opacity: aside ? controlDisabledOpacity : 1,
          child: framed
              ? compact
                    ? _compact(context, ref, look)
                    : _standard(context, look)
              : Padding(
                  padding: EdgeInsets.symmetric(horizontal: context.spacing.xs),
                  child: ChosenRow(
                    on: selected,
                    compact: compact,
                    child: compact
                        ? _compact(context, ref, look)
                        : _standard(context, look),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _lead(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      grip ?? SizedBox(width: context.spacing.sm),
      if (indented) SizedBox(width: context.spacing.lg),
    ],
  );

  Widget _standard(BuildContext context, ServerListLook look) {
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: spacing.sm + spacing.xs / 2),
      child: Row(
        children: [
          _lead(context),
          _Plate(server: server, selected: selected, look: look),
          SizedBox(width: spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: _Name(
                        server: server,
                        title: title,
                        selected: selected,
                      ),
                    ),
                    SizedBox(width: spacing.sm),
                    ServerPing(
                      serverId: server.id,
                      style: look.pingStyle,
                      tinted: look.tintedFigure,
                      compact: false,
                    ),
                  ],
                ),
                if (!server.isLocalSession) ...[
                  SizedBox(height: spacing.xs),
                  _Caption(server: server, group: group, look: look),
                ],
              ],
            ),
          ),
          ..._trailing(context),
        ],
      ),
    );
  }

  Widget _compact(BuildContext context, WidgetRef ref, ServerListLook look) {
    final spacing = context.spacing;
    final container = server.defaultContainer;
    final l10n = AppLocalizations.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      child: Row(
        children: [
          _lead(context),
          _Badged(
            server: server,
            selected: selected,
            look: look,
            child: ServerMarkIcon(
              server: server,
              size: AppIconSize.lg,
              color: context.colors.textSecondary,
            ),
          ),
          SizedBox(width: spacing.md),
          Expanded(
            child: _Name(server: server, title: title, selected: selected),
          ),
          SizedBox(width: spacing.sm),
          if (container != null)
            ProtocolChip(
              label: protocolTag(container, l10n),
              detail: protocolDetail(server, container, l10n),
              width: TagColumn.of(context),
            )
          else if (!server.isLocalSession)
            Flexible(
              child: Text(
                unconfiguredLabel(ref, server, l10n),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.typography.label.copyWith(
                  color: context.colors.textMuted,
                ),
              ),
            ),
          ServiceMarkCount(
            serverId: server.id,
            figure: false,
            padding: EdgeInsetsDirectional.only(start: spacing.sm),
          ),
          SizedBox(width: spacing.md),
          ServerPing(
            serverId: server.id,
            style: look.pingStyle,
            tinted: look.tintedFigure,
            compact: true,
          ),
          ..._trailing(context),
        ],
      ),
    );
  }

  List<Widget> _trailing(BuildContext context) {
    final spacing = context.spacing;
    if (picked case final picked?) {
      return [
        AppCheckbox(value: picked, onChanged: (_) => onTap(), label: null),
        SizedBox(width: spacing.xs),
      ];
    }
    final star = favorite;
    final open = onSettings;
    return [
      if (star != null) _Star(on: star.on, onPressed: star.onToggle),
      if (open != null)
        AppGlyphButton(
          icon: AppIcons.settings,
          size: AppIconSize.sm,
          extent: AppIconSize.sm + spacing.lg * 2,
          color: context.colors.textPrimary,
          tooltip: AppLocalizations.of(context).serverMenuSettings,
          onPressed: open,
        ),
      if (star == null && open == null) SizedBox(width: spacing.lg),
    ];
  }
}

class _Name extends ConsumerWidget {
  const _Name({required this.server, required this.selected, this.title});

  final Server server;
  final String? title;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final style = context.typography.body;
    return PrivateText(
      title ?? serverTitle(server, l10n),
      category: ref.serverNamePrivacyOf(server),
      style: selected
          ? style.copyWith(
              fontWeight: FontWeight.w600,
              fontVariations: const [FontVariation('wght', 600)],
            )
          : style,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _Plate extends StatelessWidget {
  const _Plate({
    required this.server,
    required this.selected,
    required this.look,
  });

  final Server server;
  final bool selected;
  final ServerListLook look;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return _Badged(
      server: server,
      selected: selected,
      look: look,
      child: SizedBox.square(
        dimension: AppIconSize.lg + context.spacing.sm * 2,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceSunken,
            borderRadius: context.radii.smAll,
          ),
          child: Center(
            child: ServerMarkIcon(
              server: server,
              size: AppIconSize.lg,
              color: colors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _Badged extends StatelessWidget {
  const _Badged({
    required this.server,
    required this.selected,
    required this.look,
    required this.child,
  });

  final Server server;
  final bool selected;
  final ServerListLook look;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!look.statusDot) return child;
    final colors = context.colors;
    final offset = -context.spacing.xs / 2;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        PositionedDirectional(
          top: offset,
          end: offset,
          child: LivenessBuilder(
            serverId: server.id,
            builder: (context, status) => LivenessBadge(
              status: status,
              ring: selected ? colors.surface : colors.background,
            ),
          ),
        ),
      ],
    );
  }
}

class _Caption extends ConsumerWidget {
  const _Caption({required this.server, required this.look, this.group});

  final Server server;
  final ServerGroup? group;
  final ServerListLook look;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final style = context.typography.label.copyWith(
      color: context.colors.textSecondary,
    );
    final container = server.defaultContainer;
    if (container == null) {
      return Text(unconfiguredLabel(ref, server, l10n), style: style);
    }
    // Only the address is covered by the streamer mode, not the readiness.
    final unready = readinessLabel(container, l10n);
    final detail = unready ?? (look.showAddress ? server.hostName : '');
    final said = Row(
      children: [
        ProtocolChip(
          label: protocolTag(container, l10n),
          detail: protocolDetail(server, container, l10n),
        ),
        if (group case final ServerGroup group) ...[
          SizedBox(width: spacing.sm),
          Flexible(
            child: PrivateText(
              group.name,
              category: groupNamePrivacy(group),
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
        if (detail.isNotEmpty) ...[
          SizedBox(width: spacing.sm),
          Expanded(
            child: PrivateText(
              detail,
              category: unready == null ? serverSubtitlePrivacy(server) : null,
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ],
    );
    return Row(
      children: [
        Expanded(child: said),
        ServiceMarkCount(
          serverId: server.id,
          padding: EdgeInsetsDirectional.only(start: spacing.sm),
        ),
      ],
    );
  }
}

class _Star extends StatelessWidget {
  const _Star({required this.on, required this.onPressed});

  final bool on;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      toggled: on,
      child: AppGlyphButton(
        icon: AppIcons.favorite,
        size: AppIconSize.sm,
        extent: AppIconSize.sm + context.spacing.lg * 2,
        color: on ? context.colors.accentText : context.colors.textMuted,
        tooltip: on ? l10n.serverFavoriteRemove : l10n.serverFavoriteAdd,
        onPressed: onPressed,
      ),
    );
  }
}
