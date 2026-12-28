import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/user_check.dart';
import '../../data/settings/preference_keys.dart';
import '../../data/settings/preference_writes.dart';

part 'protection_providers.g.dart';

const AppLogger _logger = AppLogger('protection');

/// How long one check holds, and how long the app may stay out of sight
/// before it locks.
const Duration protectionGrace = Duration(minutes: 1);

/// False on Linux, which has no one way to ask, and on a device without a
/// screen lock.
@Riverpod(keepAlive: true)
Future<bool> userCheckSupported(Ref ref) =>
    ref.watch(systemChannelProvider).userCheckSupported();

/// Whether the person at the device was recognised lately.
@Riverpod(keepAlive: true)
class UserCheckController extends _$UserCheckController {
  Future<bool>? _asking;

  @override
  DateTime? build() => null;

  bool isFresh() {
    final age = switch (state) {
      final at? => DateTime.now().difference(at),
      null => null,
    };
    // A clock set back makes the check old rather than eternal.
    return age != null && !age.isNegative && age < protectionGrace;
  }

  /// Asks unless a recent check still holds. One question at a time: a second
  /// caller waits for the same answer.
  Future<bool> confirm(String reason) async =>
      isFresh() || await (_asking ??= _ask(reason));

  Future<bool> _ask(String reason) async {
    try {
      final answer = await ref.read(systemChannelProvider).checkUser(reason);
      // With the screen lock gone, a refusal would shut the person out for good.
      final passed = answer != UserCheck.refused;
      if (passed) state = DateTime.now();
      return passed;
    } on AppFailure catch (failure) {
      _logger.failure('The person could not be checked', failure);
      return false;
    } finally {
      _asking = null;
    }
  }

  void forget() => state = null;
}

typedef Protection = ({bool app, bool secrets});

@Riverpod(keepAlive: true)
class ProtectionController extends _$ProtectionController {
  @override
  Protection build() {
    final preferences = ref.watch(sharedPreferencesProvider);
    return (
      app: preferences.getBool(protectionAppKey) ?? false,
      secrets: preferences.getBool(protectionSecretsKey) ?? false,
    );
  }

  /// Both ways ask first: switching on proves the check works here, switching
  /// off is what a stranger with the open app would do.
  Future<void> setApp({required bool enabled, required String reason}) async {
    if (!await ref.read(userCheckControllerProvider.notifier).confirm(reason)) {
      return;
    }
    state = (app: enabled, secrets: state.secrets);
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(protectionAppKey, enabled);
  }

  Future<void> setSecrets({
    required bool enabled,
    required String reason,
  }) async {
    if (!await ref.read(userCheckControllerProvider.notifier).confirm(reason)) {
      return;
    }
    state = (app: state.app, secrets: enabled);
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(protectionSecretsKey, enabled);
  }
}
