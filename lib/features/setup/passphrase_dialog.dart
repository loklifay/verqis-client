import 'package:material_ui/material_ui.dart';

import '../../data/ssh/closed_keys.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_text_dialog.dart';

/// [title] names the machine when the session has two keys: the server and
/// its bastion.
Future<String?> _showPassphraseDialog(BuildContext context, {String? title}) {
  final l10n = AppLocalizations.of(context);

  return showTextDialog(
    context,
    title: title ?? l10n.setupPassphraseTitle,
    header: l10n.setupPassphraseLabel,
    obscureText: true,
    trim: false,
  );
}

/// One question per closed key, the server's first. Null when one was
/// dismissed.
Future<KeyPassphrases?> askKeyPassphrases(
  BuildContext context,
  ServerCredentials credentials,
) async {
  final l10n = AppLocalizations.of(context);
  final closed = closedKeysOf(credentials);

  String? server;
  if (closed.server) {
    server = await _showPassphraseDialog(context);
    if (server == null) return null;
  }
  String? jumpHost;
  if (closed.jumpHost) {
    if (!context.mounted) return null;
    jumpHost = await _showPassphraseDialog(
      context,
      title: l10n.setupJumpHostPassphraseTitle,
    );
    if (jumpHost == null) return null;
  }
  return (server: server, jumpHost: jumpHost);
}
