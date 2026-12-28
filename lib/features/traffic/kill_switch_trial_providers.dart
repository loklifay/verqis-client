import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_protocol.dart';
import '../../data/desktop/service_providers.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../home/connection_providers.dart';
import '../settings/proxy_providers.dart';
import '../settings/settings_providers.dart';
import 'traffic_providers.dart';

part 'kill_switch_trial_providers.g.dart';

const AppLogger _logger = AppLogger('killswitch');

enum KillSwitchTrialOffer {
  /// Nothing to return to, or nobody to return it.
  none,

  /// Strict refuses the bypass of the local network that is on.
  localNetworkInTheWay,
  offered,
}

/// Whether the strict mode can be tried: from the off mode, under a service
/// that takes it back.
@riverpod
KillSwitchTrialOffer killSwitchTrialOffer(Ref ref) {
  final mode = ref.watch(
    activeTrafficPolicyProvider.select((policy) => policy.killSwitch),
  );
  final ready =
      ref.watch(desktopServiceStatusProvider).value == ServiceStatus.ready;
  if (!ready ||
      !ref.watch(serviceClientProvider).triesKillSwitch ||
      mode != KillSwitchMode.off ||
      ref.watch(killSwitchStateControllerProvider) != KillSwitchState.off ||
      ref.watch(killSwitchLiftedControllerProvider) ||
      ref.watch(killSwitchChosenAppsProvider) == null ||
      ref.watch(activeProxyProfileProvider).enabled) {
    return KillSwitchTrialOffer.none;
  }
  return ref.watch(localNetworkControllerProvider)
      ? KillSwitchTrialOffer.localNetworkInTheWay
      : KillSwitchTrialOffer.offered;
}

/// The trial itself belongs to the service, which ends it with no window open.
@Riverpod(keepAlive: true)
class KillSwitchTrialController extends _$KillSwitchTrialController {
  /// Whether a request is on its way.
  @override
  bool build() => false;

  /// Answers whether the service took it.
  Future<bool> begin() {
    final onlyApps = ref.read(killSwitchChosenAppsProvider);
    if (onlyApps == null) return SynchronousFuture(false);
    return _ask(ServiceProtocol.methodKillSwitchTrial, {
      'allowedDns': ref.read(activeTrafficPolicyProvider).allowedDnsServers,
      if (onlyApps.isNotEmpty) 'onlyApps': onlyApps,
    });
  }

  Future<bool> end() => _ask(ServiceProtocol.methodKillSwitchTrialStop, {});

  Future<bool> _ask(String method, Map<String, Object?> params) async {
    if (state) return true;
    state = true;
    try {
      await ref.read(serviceClientProvider).call(method, params);
      return true;
    } on AppFailure catch (failure) {
      _logger.failure('The service did not take $method', failure);
      return false;
    } finally {
      if (ref.mounted) state = false;
    }
  }
}
