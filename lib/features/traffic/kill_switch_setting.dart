import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop/service_setting_sync.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_protocol.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../home/connection_providers.dart';
import 'traffic_providers.dart';

/// Everything `killswitch.set` carries. [onlyApps] is the including list the
/// strict mode holds alone while no tunnel is up.
typedef KillSwitchChoice = ({
  KillSwitchMode mode,
  List<String> allowedDns,
  List<String> onlyApps,
});

/// Reaches the service even with no tunnel running: that is the point of the
/// strict mode.
final class KillSwitchSetting extends ServiceSetting<KillSwitchChoice> {
  const KillSwitchSetting();

  @override
  AppLogger get logger => const AppLogger('killswitch');

  @override
  bool enabled(WidgetRef ref) => ref.watch(onDesktopHostProvider);

  @override
  void watch(WidgetRef ref, void Function({required bool byHand}) changed) {
    ref.listen<TrafficPolicy>(activeTrafficPolicyProvider, (previous, next) {
      changed(
        byHand:
            previous?.killSwitch != next.killSwitch ||
            !listEquals(previous?.allowedDnsServers, next.allowedDnsServers),
      );
    });
    ref.listen<List<String>?>(killSwitchChosenAppsProvider, (previous, next) {
      if (!listEquals(previous, next)) changed(byHand: false);
    });
  }

  /// Unknown until the policy is read: the empty stand-in would say «off»
  /// over the strict mode the service holds. A strict mode with its programs
  /// unknown would close the whole machine in place of them.
  @override
  KillSwitchChoice? read(WidgetRef ref) {
    final stored = ref.read(editedTrafficPolicyProvider);
    if (stored == null || identical(stored, unreadTrafficPolicy)) return null;
    final policy = ref.read(activeTrafficPolicyProvider);
    final onlyApps = ref.read(killSwitchChosenAppsProvider);
    if (onlyApps == null && policy.killSwitch == KillSwitchMode.strict) {
      return null;
    }
    return (
      mode: policy.killSwitch,
      allowedDns: policy.allowedDnsServers,
      onlyApps: onlyApps ?? const [],
    );
  }

  @override
  bool same(KillSwitchChoice left, KillSwitchChoice right) =>
      left.mode == right.mode &&
      listEquals(left.allowedDns, right.allowedDns) &&
      listEquals(left.onlyApps, right.onlyApps);

  /// «Off» is skipped unless the service holds a mode: it restores what it
  /// wrote down, so a crash under the strict mode comes back blocking.
  @override
  bool worthSaying(WidgetRef ref, KillSwitchChoice value) =>
      value.mode != KillSwitchMode.off || _serviceHoldsAMode(ref);

  @override
  (String, Map<String, Object?>) request(KillSwitchChoice value) => (
    ServiceProtocol.methodKillSwitch,
    <String, Object?>{
      'mode': value.mode.name,
      'allowedDns': value.allowedDns,
      if (value.onlyApps.isNotEmpty) 'onlyApps': value.onlyApps,
    },
  );

  /// A mode the service could not write down is in force all the same.
  @override
  String failureMessage(AppLocalizations l10n, AppFailure failure) =>
      failure == const StorageFailure(StorageFailureReason.writeFailed)
      ? l10n.killSwitchUnsaved
      : l10n.killSwitchNotDelivered;

  /// `orphaned` is filters standing with no mode asking for them, so saying
  /// «off» changes nothing. `kept` waits for exactly that word.
  bool _serviceHoldsAMode(WidgetRef ref) =>
      switch (ref.read(killSwitchStateControllerProvider)) {
        KillSwitchState.off || KillSwitchState.orphaned => false,
        _ => true,
      };
}
