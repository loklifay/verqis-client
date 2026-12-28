import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/desktop/service_registration.dart';

import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import 'traffic_providers.dart';

/// What the kill switch does now, whatever mode is chosen. Null while nobody
/// answers for filters that may stand.
KillSwitchState? killSwitchInForce(WidgetRef ref) {
  final state = ref.watch(killSwitchStateControllerProvider);
  if (!ref.watch(onDesktopHostProvider) ||
      ref.watch(desktopServiceStatusProvider).value == ServiceStatus.ready) {
    return state;
  }
  if (killSwitchServiceMissing(ref)) return KillSwitchState.off;
  final mode = ref.watch(
    activeTrafficPolicyProvider.select((policy) => policy.killSwitch),
  );
  return mode == KillSwitchMode.off && !state.closesNetwork
      ? KillSwitchState.off
      : null;
}

/// An uninstalled service leaves no filters.
bool killSwitchServiceMissing(WidgetRef ref) {
  if (ref.watch(desktopServiceStatusProvider).value !=
      ServiceStatus.unavailable) {
    return false;
  }
  final stopped = ref.watch(desktopServiceStoppedProvider);
  return stopped is AsyncData<ServiceRegistered?> && stopped.value == null;
}

AppMessageKind killSwitchKind(
  KillSwitchState? state,
  KillSwitchShortfall shortfall,
) => switch (state) {
  null => AppMessageKind.warning,
  KillSwitchState.off || KillSwitchState.waiting => AppMessageKind.info,
  KillSwitchState.tunnel => AppMessageKind.success,
  KillSwitchState.blocking =>
    shortfall == KillSwitchShortfall.none
        ? AppMessageKind.success
        : AppMessageKind.warning,
  KillSwitchState.failed ||
  KillSwitchState.orphaned ||
  KillSwitchState.kept ||
  KillSwitchState.switchedOff => AppMessageKind.important,
};
