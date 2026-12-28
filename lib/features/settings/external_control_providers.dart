import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/settings/preference_writes.dart';

part 'external_control_providers.g.dart';

const String _externalControlEnabledKey = 'app.externalControl';
const String _externalControlSecretKey = 'app.externalControlSecret';

const Set<String> externalControlPreferenceKeys = <String>{
  _externalControlEnabledKey,
  _externalControlSecretKey,
};

const AppLogger _logger = AppLogger('external-control');

/// The alphabet the secret is drawn from: unambiguous in a terminal and safe
/// to paste into a shell without quoting.
const String _secretAlphabet =
    'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';

const int secretLength = 16;

@immutable
final class ExternalControlSettings {
  const ExternalControlSettings({required this.enabled, required this.secret});

  static const ExternalControlSettings off = ExternalControlSettings(
    enabled: false,
    secret: '',
  );

  final bool enabled;
  final String secret;

  @override
  bool operator ==(Object other) =>
      other is ExternalControlSettings &&
      other.enabled == enabled &&
      other.secret == secret;

  @override
  int get hashCode => Object.hash(enabled, secret);
}

/// Off by default. The secret survives turning the feature off and on, so
/// scripts written against it keep working.
@Riverpod(keepAlive: true)
class ExternalControlController extends _$ExternalControlController {
  @override
  ExternalControlSettings build() {
    final preferences = ref.watch(sharedPreferencesProvider);
    return ExternalControlSettings(
      enabled: preferences.getBool(_externalControlEnabledKey) ?? false,
      secret: preferences.getString(_externalControlSecretKey) ?? '',
    );
  }

  /// One change at a time, each built on the one before it.
  Future<void> _writes = Future<void>.value();

  /// Pushes this side's state to the receiver, whose own store can drift after
  /// a data clear or a restore.
  Future<void> apply() async {
    await _apply(state);
  }

  Future<Result<void>> set({required bool enabled}) => _write(
    (current) => ExternalControlSettings(
      enabled: enabled,
      secret: current.secret.isEmpty && enabled ? newSecret() : current.secret,
    ),
  );

  Future<Result<void>> regenerate() => _write(
    (current) =>
        ExternalControlSettings(enabled: current.enabled, secret: newSecret()),
  );

  Future<Result<void>> _write(
    ExternalControlSettings Function(ExternalControlSettings current) change,
  ) {
    final result = _writes.then((_) => _take(change(state)));
    _writes = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  /// Shown only once both copies hold it. This side's copy goes first: every
  /// start pushes it to the receiver, and a stale one would undo the change.
  Future<Result<void>> _take(ExternalControlSettings settings) async {
    final before = state;
    if (settings == before) return const Result.success(null);
    if (!await _keep(settings, before)) {
      return const Result.failure(
        StorageFailure(StorageFailureReason.writeFailed),
      );
    }
    if (!await _apply(settings)) {
      await _keep(before, settings);
      return const Result.failure(
        PlatformFailure(PlatformFailureReason.callFailed),
      );
    }
    state = settings;
    return const Result.success(null);
  }

  /// All or nothing: a switch kept without its secret goes back to [before].
  Future<bool> _keep(
    ExternalControlSettings settings,
    ExternalControlSettings before,
  ) async {
    final preferences = ref.read(sharedPreferencesProvider);
    if (!await preferences.keepBool(
      _externalControlEnabledKey,
      settings.enabled,
    )) {
      return false;
    }
    if (await preferences.keepString(
      _externalControlSecretKey,
      settings.secret,
    )) {
      return true;
    }
    await preferences.keepBool(_externalControlEnabledKey, before.enabled);
    return false;
  }

  /// The receiver runs without a Dart isolate, so the platform keeps a copy.
  /// Only Android has one to refuse.
  Future<bool> _apply(ExternalControlSettings settings) async {
    try {
      final taken = await ref
          .read(systemChannelProvider)
          .setExternalControl(
            enabled: settings.enabled,
            secret: settings.secret,
          );
      if (taken || defaultTargetPlatform != TargetPlatform.android) return true;
      _logger.warning('The platform could not write the external control');
      return false;
    } on PlatformFailure catch (error, stackTrace) {
      _logger.warning(
        'The platform did not take the external control',
        error,
        stackTrace,
      );
      return false;
    }
  }
}

String newSecret() {
  final random = Random.secure();
  return String.fromCharCodes([
    for (var index = 0; index < secretLength; index++)
      _secretAlphabet.codeUnitAt(random.nextInt(_secretAlphabet.length)),
  ]);
}
