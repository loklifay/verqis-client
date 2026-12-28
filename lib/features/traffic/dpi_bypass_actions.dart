import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_dialog.dart';
import '../home/connection_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/settings_providers.dart';

/// Turning the bypass off takes the session with no server down with it:
/// that session is the bypass, so it asks first.
Future<void> setDpiBypass(
  BuildContext context,
  WidgetRef ref, {
  required bool enabled,
}) async {
  final bypass = ref.read(dpiBypassEnabledControllerProvider.notifier);
  final servers = ref.read(serversControllerProvider.notifier);
  if (!enabled && ref.read(localSessionActiveProvider)) {
    // The warning is shown only while the session is live.
    final live =
        ref.read(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    if (live) {
      final l10n = AppLocalizations.of(context);
      final confirmed = await showAppConfirm(
        context: context,
        title: l10n.dpiBypassOffTitle,
        message: l10n.dpiBypassOffMessage,
        icon: AppIcons.dpiBypass,
        confirmLabel: l10n.dpiBypassOffConfirm,
      );
      if (!confirmed) return;
    }
    // The switch goes first so a session raised again reads the bypass as off.
    await bypass.set(enabled: false);
    await servers.deactivate();
    return;
  }
  await bypass.set(enabled: enabled);
}
