import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/home_list_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/private_text.dart';
import 'liveness_marks.dart';
import 'server_labels.dart';
import 'server_menu.dart';
import 'server_row_parts.dart';

/// A server in the dropdown under the ring, which marks the chosen one by its
/// icon alone.
class ServerListTile extends ConsumerWidget {
  const ServerListTile({
    required this.server,
    required this.selected,
    required this.onTap,
    this.look = const HomeListLook(),
    super.key,
  });

  final Server server;
  final bool selected;
  final VoidCallback onTap;
  final HomeListLook look;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final aside = server.hidden && !selected;
    // The selected flag goes over the anchor so it lands in the node with the name.
    return Semantics(
      selected: selected,
      child: AppMenuAnchor(
        entries: buildServerMenu(context: context, ref: ref, server: server),
        onTap: onTap,
        child: Opacity(
          opacity: aside ? controlDisabledOpacity : 1,
          child: _row(context),
        ),
      ),
    );
  }

  Widget _row(BuildContext context) {
    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: spacing.lg,
        vertical: spacing.md,
      ),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              _Mark(server: server, selected: selected),
              if (look.statusDot)
                PositionedDirectional(
                  top: -spacing.xs / 2,
                  end: -spacing.xs / 2,
                  child: LivenessBuilder(
                    serverId: server.id,
                    builder: (context, status) => LivenessBadge(
                      status: status,
                      ring: context.colors.background,
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(width: spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(child: _Name(server: server)),
                    SizedBox(width: spacing.sm),
                    ServerPing(
                      serverId: server.id,
                      style: look.pingStyle,
                      tinted: look.tintedFigure,
                      compact: false,
                    ),
                  ],
                ),
                if (_Caption.has(server)) ...[
                  SizedBox(height: spacing.xs),
                  _Caption(server: server, showAddress: look.showAddress),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Name extends ConsumerWidget {
  const _Name({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PrivateText(
    serverTitle(server, AppLocalizations.of(context)),
    category: ref.serverNamePrivacyOf(server),
    style: context.typography.body,
    overflow: TextOverflow.ellipsis,
  );
}

class _Mark extends StatelessWidget {
  const _Mark({required this.server, required this.selected});

  final Server server;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = selected ? colors.onAccent : colors.textSecondary;
    return SizedBox.square(
      dimension: AppIconSize.md + context.spacing.sm * 2,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? colors.accent : colors.surfaceSunken,
          borderRadius: context.radii.smAll,
        ),
        child: Center(
          child: ServerMarkIcon(
            server: server,
            size: AppIconSize.md,
            color: foreground,
          ),
        ),
      ),
    );
  }
}

class _Caption extends ConsumerWidget {
  const _Caption({required this.server, required this.showAddress});

  final Server server;
  final bool showAddress;

  static bool has(Server server) => !server.isLocalSession;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final style = context.typography.label.copyWith(
      color: context.colors.textSecondary,
    );
    final container = server.defaultContainer;
    if (container == null) {
      return Text(unconfiguredLabel(ref, server, l10n), style: style);
    }
    // Only the address is covered by the streamer mode, not the readiness.
    final unready = readinessLabel(container, l10n);
    final detail = unready ?? (showAddress ? server.hostName : '');
    return Row(
      children: [
        ProtocolTagBox(label: protocolLabel(container, l10n)),
        if (detail.isNotEmpty) ...[
          SizedBox(width: context.spacing.sm),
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
  }
}
