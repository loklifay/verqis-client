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
import '../traffic/traffic_providers.dart';
import 'proxy_providers.dart';

const String _lastModeKey = 'proxy.lastMode';

const Set<String> proxyActionKeys = <String>{_lastModeKey};

/// What a switch turning the proxy on brings back: the last mode chosen here,
/// this machine only before any.
ProxyMode lastProxyMode(WidgetRef ref) => switch (ProxyMode.values
    .asNameMap()[ref.read(sharedPreferencesProvider).getString(_lastModeKey)]) {
  final mode? when mode != ProxyMode.off => mode,
  _ => ProxyMode.loopback,
};

/// A port under the kill switch is refused by the service, so the kill switch
/// goes first, and only on the person's word.
Future<void> chooseProxyMode(
  BuildContext context,
  WidgetRef ref,
  ProxyMode mode, {
  required bool wasEnabled,
}) async {
  final preferences = ref.read(sharedPreferencesProvider);
  if (mode != ProxyMode.off &&
      !wasEnabled &&
      ref.read(activeTrafficPolicyProvider).killSwitch != KillSwitchMode.off &&
      !await turnOffKillSwitchForProxy(context, ref)) {
    return;
  }
  final result = await ref
      .read(proxyProfileControllerProvider.notifier)
      .setMode(mode);
  if (result is Success<void> && mode != ProxyMode.off) {
    await preferences.persistString(_lastModeKey, mode.name);
  }
}

Future<bool> turnOffKillSwitchForProxy(
  BuildContext context,
  WidgetRef ref,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final policy = ref.read(trafficPolicyControllerProvider.notifier);
  final confirmed = await showAppConfirm(
    context: context,
    title: l10n.proxyKillSwitchConflictTitle,
    message: l10n.proxyKillSwitchConflictMessage,
    icon: AppIcons.killSwitch,
    confirmLabel: l10n.proxyKillSwitchTurnOff,
    danger: true,
  );
  if (!confirmed) return false;
  if (await policy.setKillSwitch(KillSwitchMode.off) case Failure(
    :final failure,
  )) {
    toasts.failure(failure, l10n);
    return false;
  }
  return true;
}
