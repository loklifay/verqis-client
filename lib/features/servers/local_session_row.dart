import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../domain/server/local_session.dart';
import 'local_session_conflicts.dart';
import 'server_list_row.dart';
import 'server_list_tile.dart';
import 'server_switch.dart';
import 'servers_providers.dart';

/// Choosing it again opens the bypass screen, its only settings.
class LocalSessionRow extends ConsumerWidget {
  const LocalSessionRow({this.beforeTap, this.live = false, super.key});

  /// The dropdown has to close before the screen behind it changes.
  final VoidCallback? beforeTap;

  /// On the server list rather than in the dropdown.
  final bool live;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(activeServerProvider)?.id == localSessionId;
    void open() {
      beforeTap?.call();
      if (selected) {
        unawaited(context.push(AppRoutes.dpiBypass));
        return;
      }
      // Refused only once connecting, when a live tunnel may be down already.
      final conflicts = ref.read(localSessionConflictsProvider);
      unawaited(
        conflicts.isEmpty
            ? switchServer(context, localSessionServer)
            : showLocalSessionConflicts(context, conflicts),
      );
    }

    if (!live) {
      return ServerListTile(
        server: localSessionServer,
        selected: selected,
        onTap: open,
      );
    }
    return ServerListRow(
      server: localSessionServer,
      selected: selected,
      onSettings: () => unawaited(context.push(AppRoutes.dpiBypass)),
      onTap: open,
    );
  }
}
