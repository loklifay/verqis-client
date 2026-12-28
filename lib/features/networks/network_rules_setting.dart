import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop/service_setting_sync.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_protocol.dart';
import '../../data/network/trusted_networks_codec.dart';
import '../../domain/network/trusted_network.dart';
import '../../l10n/app_localizations.dart';
import '../settings/settings_providers.dart';
import 'trusted_networks_providers.dart';

typedef NetworkRules = (
  List<(NetworkFingerprint, String?)> trusted,
  bool connect,
);

/// Neither a choice nor part of a backup: what this account owes the service.
const String _owedKey = 'networks.rulesOwed';

const Set<String> networkRulesPreferenceKeys = <String>{_owedKey};

/// Stated in full every time, the empty list included: the service keeps its
/// own copy for boot, and a stale one would keep acting on forgotten networks.
final class NetworkRulesSetting extends ServiceSetting<NetworkRules> {
  const NetworkRulesSetting();

  @override
  AppLogger get logger => const AppLogger('networks');

  @override
  bool enabled(WidgetRef ref) => ref.watch(networkRulesInServiceProvider);

  /// An emptied list is otherwise never said to the service after a restart.
  @override
  String get owedKey => _owedKey;

  @override
  void watch(WidgetRef ref, void Function({required bool byHand}) changed) {
    ref.listen<AsyncValue<List<TrustedNetwork>>>(
      trustedNetworksControllerProvider,
      (previous, next) {
        // Still the list from before the change.
        if (next.isLoading) return;
        changed(byHand: previous?.value != null);
      },
    );
    ref.listen<bool>(
      autoConnectControllerProvider,
      (previous, next) => changed(byHand: true),
    );
  }

  @override
  NetworkRules? read(WidgetRef ref) {
    final networks = ref.read(trustedNetworksControllerProvider).value;
    if (networks == null) return null;
    return (
      [for (final network in networks) network.place],
      ref.read(autoConnectControllerProvider),
    );
  }

  @override
  bool same(NetworkRules left, NetworkRules right) =>
      left.$2 == right.$2 && listEquals(left.$1, right.$1);

  /// Misses only a list emptied while the application was not running, such as
  /// a store deleted by hand.
  @override
  bool worthSaying(WidgetRef ref, NetworkRules value) => value.$1.isNotEmpty;

  @override
  (String, Map<String, Object?>) request(NetworkRules value) => (
    ServiceProtocol.methodNetworkRules,
    <String, Object?>{
      'trusted': [
        for (final (fingerprint, routerMac) in value.$1)
          <String, Object?>{
            ...encodeFingerprint(fingerprint),
            NetworkKeys.gatewayMac: ?routerMac,
          },
      ],
      'connect': value.$2,
    },
  );

  @override
  String failureMessage(AppLocalizations l10n, AppFailure failure) =>
      l10n.trustedNetworksNotDelivered;
}
