import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../domain/server/subscription.dart';
import '../../domain/settings/server_list_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../icons/chosen_icon_view.dart';
import 'liveness_marks.dart';
import 'servers_providers.dart';

/// The server's own icon, or the bypass glyph of the session with no server.
class ServerMarkIcon extends StatelessWidget {
  const ServerMarkIcon({
    required this.server,
    required this.size,
    required this.color,
    super.key,
  });

  final Server server;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => server.isLocalSession
      ? Icon(AppIcons.dpiBypass, size: size, color: color)
      : ChosenIconView(icon: server.icon, size: size, color: color);
}

/// Said in place of the protocol of a server that has none: a Premium
/// country is issued one on connecting.
String unconfiguredLabel(WidgetRef ref, Server server, AppLocalizations l10n) {
  final premium = ref.watch(
    serversControllerProvider.select(
      (state) =>
          state.value?.catalog.groupOf(server.id)?.source is PremiumSource,
    ),
  );
  return premium ? l10n.premiumIssuedOnConnect : l10n.serverStateNoProtocol;
}

class ProtocolTagBox extends StatelessWidget {
  const ProtocolTagBox({required this.label, this.trailing, super.key});

  final String label;

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        borderRadius: context.radii.smAll,
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          spacing.sm,
          spacing.xs / 2,
          trailing == null ? spacing.sm : spacing.xs,
          spacing.xs / 2,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.typography.label.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
            if (trailing case final Widget trailing) ...[
              SizedBox(width: spacing.xs),
              trailing,
            ],
          ],
        ),
      ),
    );
  }
}

/// The figure and the bars as one line of text, so both stand on the name's
/// baseline.
class ServerPing extends StatelessWidget {
  const ServerPing({
    required this.serverId,
    required this.style,
    required this.tinted,
    required this.compact,
    super.key,
  });

  final String serverId;
  final PingStyle style;

  /// The figure in the colour of its speed instead of a quiet one.
  final bool tinted;

  /// Only a measured figure is written, anything else is the bars alone.
  final bool compact;

  @override
  Widget build(BuildContext context) => LivenessBuilder(
    serverId: serverId,
    builder: (context, status) {
      final colors = context.colors;
      final text = context.typography.label;
      final answered = status.dot != LivenessDot.none;
      final figure = style != PingStyle.bars;
      final bars = style != PingStyle.figure;
      final color = !answered
          ? colors.textMuted
          : tinted
          ? status.color
          : colors.textSecondary;
      return Text.rich(
        TextSpan(
          style: text.copyWith(
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          children: [
            if (figure && (answered || !bars || !compact))
              TextSpan(text: status.label),
            if (figure && bars && (answered || !compact))
              WidgetSpan(child: SizedBox(width: context.spacing.sm)),
            if (bars)
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: PingBars(
                  status: status,
                  height: (text.fontSize ?? AppIconSize.sm) * 0.85,
                ),
              ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    },
  );
}
