import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/result.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/settings/proxy_profile.dart';
import '../../domain/traffic/rule_group.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_dialog.dart';
import '../settings/proxy_providers.dart';
import '../settings/settings_providers.dart';
import 'traffic_providers.dart';

const String _lastModeKey = 'killSwitch.lastMode';

const Set<String> killSwitchActionKeys = <String>{_lastModeKey};

/// What a switch turning the kill switch on brings back: the last mode chosen
/// here, soft before any.
KillSwitchMode lastKillSwitchMode(WidgetRef ref) => switch (KillSwitchMode
    .values
    .asNameMap()[ref.read(sharedPreferencesProvider).getString(_lastModeKey)]) {
  final mode? when mode != KillSwitchMode.off => mode,
  _ => KillSwitchMode.soft,
};

/// A proxy port is refused under any mode, and strict takes the local
/// network away: both are asked about first.
Future<void> chooseKillSwitchMode(
  BuildContext context,
  WidgetRef ref,
  KillSwitchMode mode,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final policies = ref.read(trafficPolicyControllerProvider.notifier);
  final proxies = ref.read(proxyProfileControllerProvider.notifier);
  final preferences = ref.read(sharedPreferencesProvider);
  final modeBefore = ref.read(activeTrafficPolicyProvider).killSwitch;
  if (mode == modeBefore) return;
  final proxyBefore = ref.read(activeProxyProfileProvider).mode;
  final dropsProxy = mode != KillSwitchMode.off && proxyBefore != ProxyMode.off;
  if (dropsProxy) {
    final confirmed = await showAppConfirm(
      context: context,
      title: l10n.killSwitchProxyConflictTitle,
      message: l10n.killSwitchProxyConflictMessage,
      icon: AppIcons.killSwitch,
      confirmLabel: l10n.killSwitchProxyTurnOff,
      danger: true,
    );
    if (!confirmed || !context.mounted) return;
  }
  final dropsLocalNetwork =
      mode == KillSwitchMode.strict && ref.read(localNetworkControllerProvider);
  if (dropsLocalNetwork) {
    final confirmed = await showAppConfirm(
      context: context,
      title: l10n.killSwitchStrictDropsLocalNetworkTitle,
      message: l10n.killSwitchLocalNetworkConflict,
      icon: AppIcons.networkClosed,
      confirmLabel: l10n.commonApply,
    );
    if (!confirmed) return;
  }
  if (dropsProxy) {
    if (await proxies.setMode(ProxyMode.off) case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return;
    }
  }
  final result = dropsLocalNetwork
      ? await policies.setKillSwitchAndLocalNetwork(mode, localNetwork: false)
      : await policies.setKillSwitch(mode);
  if (result case Failure(:final failure)) {
    if (dropsProxy) await proxies.setMode(proxyBefore);
    toasts.failure(failure, l10n);
    return;
  }
  if (mode != KillSwitchMode.off) {
    await preferences.persistString(_lastModeKey, mode.name);
  }
  // Strict mode cannot be seen to land, so it comes with an undo.
  if (mode == KillSwitchMode.strict && !dropsLocalNetwork) {
    toasts.undoable(
      l10n.killSwitchStrictOn,
      undoLabel: l10n.commonUndo,
      onUndo: () async {
        if (await policies.setKillSwitch(modeBefore) case Failure(
          :final failure,
        )) {
          toasts.failure(failure, l10n);
          return;
        }
        if (dropsProxy && modeBefore == KillSwitchMode.off) {
          if (await proxies.setMode(proxyBefore) case Failure(:final failure)) {
            toasts.failure(failure, l10n);
          }
        }
      },
    );
  }
}
