import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/ip/ssh_address.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_field.dart';
import '../settings/privacy_providers.dart';
import 'ssh_secret_field.dart';

/// Owned by the screen that builds it, which keeps what was typed after the
/// widget is gone.
final class JumpHostControllers {
  JumpHostControllers();

  final TextEditingController host = TextEditingController();
  final TextEditingController port = TextEditingController(text: '22');
  final TextEditingController user = TextEditingController(text: 'root');
  final TextEditingController secret = TextEditingController();

  /// Null while there is no address: an empty host would fail a server that is
  /// reachable directly.
  SshJumpHost? get value {
    final address = parseSshAddress(host.text);
    if (address.host.isEmpty) return null;
    return SshJumpHost(
      hostName: address.host,
      credentials: ServerCredentials(
        userName: user.text.trim(),
        secretData: secret.text.trim(),
        port: address.port ?? int.tryParse(port.text.trim()) ?? 22,
      ),
    );
  }

  void fill(SshJumpHost? jumpHost) {
    if (jumpHost == null) return;
    host.text = jumpHost.hostName;
    port.text = '${jumpHost.credentials.port}';
    user.text = jumpHost.credentials.userName;
    secret.text = jumpHost.credentials.secretData;
  }

  void dispose() {
    host.dispose();
    port.dispose();
    user.dispose();
    secret.dispose();
  }
}

/// A machine the SSH session is opened through, like `ssh -J`. Stands on a
/// card without padding: the switch row has its own inset, the fields one.
class SshJumpHostFields extends StatelessWidget {
  const SshJumpHostFields({
    required this.controllers,
    required this.enabled,
    required this.onEnabledChanged,
    required this.onChanged,
    this.stored = false,
    super.key,
  });

  final JumpHostControllers controllers;
  final bool enabled;
  final ValueChanged<bool> onEnabledChanged;
  final VoidCallback onChanged;

  /// See [SshSecretField.stored].
  final bool stored;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSwitchTile(
          title: l10n.setupJumpHostTitle,
          subtitle: l10n.setupJumpHostSubtitle,
          value: enabled,
          onChanged: onEnabledChanged,
        ),
        if (enabled)
          Padding(
            padding: EdgeInsets.fromLTRB(spacing.lg, 0, spacing.lg, spacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppTextField(
                  controller: controllers.host,
                  header: l10n.setupJumpHostAddress,
                  hint: l10n.setupCredentialsHostHint,
                  privacy: PrivacyCategory.addresses,
                  keyboardType: TextInputType.url,
                  onChanged: (_) => onChanged(),
                ),
                SizedBox(height: spacing.lg),
                AppTextField(
                  controller: controllers.port,
                  header: l10n.setupCredentialsPort,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => onChanged(),
                ),
                SizedBox(height: spacing.lg),
                AppTextField(
                  controller: controllers.user,
                  header: l10n.setupCredentialsUser,
                  literal: true,
                  onChanged: (_) => onChanged(),
                ),
                SizedBox(height: spacing.lg),
                SshSecretField(
                  controller: controllers.secret,
                  hint: l10n.setupJumpHostSecretHint,
                  stored: stored,
                  onChanged: onChanged,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
