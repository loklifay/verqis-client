import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop/service_setting_sync.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_protocol.dart';
import '../../l10n/app_localizations.dart';
import 'traffic_providers.dart';

/// Neither a choice nor part of a backup: what this account owes the service.
const String _owedKey = 'traffic.invisibilityOwed';

const Set<String> invisibilityPreferenceKeys = <String>{_owedKey};

/// Acts on a live session at once, so it does not ride along with the config.
/// The service keeps its copy for a session raised at boot.
final class InvisibilitySetting extends ServiceSetting<bool> {
  const InvisibilitySetting();

  @override
  AppLogger get logger => const AppLogger('invisibility');

  @override
  bool enabled(WidgetRef ref) => ref.watch(onDesktopHostProvider);

  /// «Off» is otherwise never said to the service after a restart.
  @override
  String get owedKey => _owedKey;

  @override
  void watch(WidgetRef ref, void Function({required bool byHand}) changed) {
    ref.listen<bool?>(
      trafficPolicyControllerProvider.select(
        (policy) => policy.value?.invisibleOnLan,
      ),
      (previous, next) => changed(byHand: previous != null),
    );
  }

  /// Off what [watch] listens to: a provider derived from it is still stale as
  /// it fires. Null until read, as the empty policy would say «off» over «on».
  @override
  bool? read(WidgetRef ref) {
    final policy = ref.read(trafficPolicyControllerProvider).value;
    if (policy == null || identical(policy, unreadTrafficPolicy)) return null;
    return policy.invisibleOnLan;
  }

  @override
  bool same(bool left, bool right) => left == right;

  /// The service starts from its own copy, and «off» it is told only once
  /// changed by hand.
  @override
  bool worthSaying(WidgetRef ref, bool value) => value;

  @override
  (String, Map<String, Object?>) request(bool value) =>
      (ServiceProtocol.methodInvisibility, <String, Object?>{'enabled': value});

  @override
  String failureMessage(AppLocalizations l10n, AppFailure failure) =>
      l10n.invisibilityNotDelivered;
}
