import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/platform/platform_providers.dart';
import '../../domain/server/local_session.dart';
import 'server_menu.dart';
import 'servers_providers.dart';

class _CopyServerLinkIntent extends Intent {
  const _CopyServerLinkIntent();
}

class _DeleteServerIntent extends Intent {
  const _DeleteServerIntent();
}

/// Only on screens without selectable text, where `Ctrl+C` is the selection's.
/// The [Focus] makes them reachable from a clicked screen but is never a
/// traversal stop. The same shape with or without a server keeps focus.
class ServerShortcuts extends ConsumerWidget {
  const ServerShortcuts({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = switch (ref.watch(activeServerProvider)) {
      final server? when !server.isLocalSession => server,
      _ => null,
    };

    return Shortcuts(
      shortcuts: server != null
          ? const {
              SingleActivator(LogicalKeyboardKey.keyC, control: true):
                  _CopyServerLinkIntent(),
              SingleActivator(LogicalKeyboardKey.delete): _DeleteServerIntent(),
            }
          : const {},
      child: Actions(
        actions: {
          if (server != null) ...{
            _CopyServerLinkIntent: CallbackAction<_CopyServerLinkIntent>(
              onInvoke: (_) => copyServerLink(context, ref, server),
            ),
            _DeleteServerIntent: CallbackAction<_DeleteServerIntent>(
              onInvoke: (_) => deleteServer(context, ref, server),
            ),
          },
        },
        child: Focus(
          autofocus: !ref.watch(deviceTraitsControllerProvider).isTelevision,
          skipTraversal: true,
          child: child,
        ),
      ),
    );
  }
}
