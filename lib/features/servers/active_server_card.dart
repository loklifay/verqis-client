import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/panes.dart';
import 'server_list_row.dart';

/// The active server over the list, wherever its own row has scrolled.
/// A press opens its settings, as a press on the chosen row does.
class ActiveServerCard extends ConsumerWidget {
  const ActiveServerCard({required this.server, super.key});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final spacing = context.spacing;
    void open() => server.isLocalSession
        ? unawaited(context.push(AppRoutes.dpiBypass))
        : context.openFromList('${AppRoutes.serverDetails}?id=${server.id}');
    final opens = server.isLocalSession || server.hasSettings;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: spacing.xs),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: context.radii.lgAll,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                spacing.md,
                spacing.sm,
                spacing.md,
                0,
              ),
              child: Text(
                AppLocalizations.of(context).serverListActiveCardLabel,
                style: context.typography.label.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ),
            ServerListRow(
              server: server,
              selected: false,
              framed: true,
              onSettings: opens ? open : null,
              onTap: opens ? open : () {},
            ),
          ],
        ),
      ),
    );
  }
}
