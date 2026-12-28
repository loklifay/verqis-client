import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/settings/cached_preference_reader.dart';
import '../../data/settings/preference_keys.dart';
import '../../data/settings/session_preferences.dart';
import '../../domain/settings/privacy.dart';
import '../../data/settings/preference_writes.dart';
import '../../data/tunnel/location_override.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../servers/servers_providers.dart';
import 'proxy_providers.dart';

export '../../domain/settings/privacy.dart';

part 'privacy_providers.g.dart';

const Set<String> privacyPreferenceKeys = <String>{
  privacyEnabledKey,
  privacyCategoriesKey,
  privacyKnownCategoriesKey,
  privacyOwnCategoriesKey,
  privacySecureScreenKey,
  protectionAppKey,
  protectionSecretsKey,
  lockScreenNotificationKey,
  locationOverrideKey,
};

const AppLogger _logger = AppLogger('privacy');

@Riverpod(keepAlive: true)
class PrivacyController extends _$PrivacyController {
  @override
  PrivacySettings build() => storedPrivacy(
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider)),
  );

  Future<void> setEnabled({required bool enabled}) async {
    if (state.enabled == enabled) return;
    state = state.copyWith(enabled: enabled);
    await _persist();
  }

  Future<void> toggle() => setEnabled(enabled: !state.enabled);

  Future<void> setCategory(
    PrivacyCategory category, {
    required bool hidden,
  }) async {
    final categories = {...state.categories};
    if (hidden) {
      categories.add(category);
    } else {
      categories.remove(category);
    }
    await setCategories(categories);
  }

  Future<void> setCategories(Set<PrivacyCategory> categories) async {
    state = state.covering({...categories});
    await _persist();
  }

  Future<void> returnOwn() async {
    if (state.own case final own?) await setCategories(own);
  }

  /// Both sets are written along with the categories known now, as a list says
  /// nothing of one it was stored before.
  Future<void> _persist() async {
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistBool(privacyEnabledKey, state.enabled);
    await preferences.persistStringList(privacyCategoriesKey, [
      for (final category in state.categories) category.name,
    ]);
    if (state.own case final own?) {
      await preferences.persistStringList(privacyOwnCategoriesKey, [
        for (final category in own) category.name,
      ]);
    }
    await preferences.persistStringList(privacyKnownCategoriesKey, [
      for (final category in PrivacyCategory.values) category.name,
    ]);
  }
}

/// Per category, so a row watching one is not rebuilt by another.
@Riverpod(keepAlive: true)
bool privacyHides(Ref ref, PrivacyCategory category) =>
    ref.watch(privacyControllerProvider).hides(category);

/// Asked of the platform: Windows answers yes only with
/// `WDA_EXCLUDEFROMCAPTURE`, and the older value blacks the window out locally.
@Riverpod(keepAlive: true)
Future<bool> secureScreenSupported(Ref ref) =>
    ref.watch(systemChannelProvider).secureScreenSupported();

/// Android alone: the desktop service has no shade to write into.
@Riverpod(keepAlive: true)
bool tunnelNotificationSupported(Ref ref) => Platform.isAndroid;

/// Hands the platform the choice for the tile and the widget, which outlive the
/// session. One call at a time, each with the choice as it stands by then.
@Riverpod(keepAlive: true)
class ServerNameHiding extends _$ServerNameHiding {
  Future<void> _telling = Future<void>.value();

  @override
  void build() {
    if (!ref.watch(tunnelNotificationSupportedProvider)) return;
    ref.listen(
      privacyHidesProvider(PrivacyCategory.notification),
      (_, _) => _telling = _telling.then((_) => _tell()),
      fireImmediately: true,
    );
  }

  Future<void> _tell() async {
    if (!ref.mounted) return;
    try {
      await ref
          .read(tunnelChannelProvider)
          .hideServerName(
            hidden: ref.read(
              privacyHidesProvider(PrivacyCategory.notification),
            ),
          );
    } on AppFailure catch (failure) {
      _logger.failure(
        'The platform kept showing the server as before',
        failure,
      );
    }
  }
}

/// Acted on by the service, so it travels with the config like the other
/// notification settings.
@Riverpod(keepAlive: true)
class LockScreenNotificationController
    extends _$LockScreenNotificationController {
  @override
  bool build() => storedLockScreenNotificationHidden(
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider)),
  );

  Future<void> setHidden({required bool hidden}) async {
    if (state == hidden) return;
    state = hidden;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(lockScreenNotificationKey, hidden);
  }
}

/// Not tied to the streamer mode, so switching that off to read something
/// does not open the shutter.
@Riverpod(keepAlive: true)
class SecureScreenController extends _$SecureScreenController {
  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(privacySecureScreenKey) ??
      false;

  /// The flag belongs to a window, and every launch brings a new one.
  Future<void> apply() => _tell(enabled: state);

  /// The choice is kept even when the window refuses it: the next launch
  /// tries again, and [SecureScreenRefused] says so meanwhile.
  Future<void> setEnabled({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await _tell(enabled: enabled);
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(privacySecureScreenKey, enabled);
  }

  Future<void> _tell({required bool enabled}) async {
    if (!await ref.read(secureScreenSupportedProvider.future)) return;
    var taken = false;
    try {
      taken = await ref
          .read(systemChannelProvider)
          .setSecureScreen(enabled: enabled);
      if (!taken) _logger.warning('The window refused the screenshot ban');
    } on AppFailure catch (failure) {
      _logger.failure('The window would not take the screenshot ban', failure);
    }
    if (ref.mounted) {
      ref.read(secureScreenRefusedProvider.notifier).report(refused: !taken);
    }
  }
}

/// Whether the window refused the last choice it was told, as opposed to what
/// was chosen.
@Riverpod(keepAlive: true)
class SecureScreenRefused extends _$SecureScreenRefused {
  @override
  bool build() => false;

  void report({required bool refused}) => state = refused;
}

/// Android alone: the providers to stand in for are its location providers.
@Riverpod(keepAlive: true)
bool locationOverrideSupported(Ref ref) => Platform.isAndroid;

/// Acted on by the service, so it travels with the config.
@Riverpod(keepAlive: true)
class LocationOverrideController extends _$LocationOverrideController {
  @override
  bool build() => storedLocationOverride(
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider)),
  );

  Future<void> setEnabled({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(locationOverrideKey, enabled);
  }
}

/// Asked again on every resume: the choice is made in the developer settings,
/// which nothing here hears from.
@riverpod
Future<bool> mockLocationAllowed(Ref ref) async {
  final lifecycle = AppLifecycleListener(onShow: ref.invalidateSelf);
  ref.onDispose(lifecycle.dispose);
  return ref.watch(systemChannelProvider).mockLocationAllowed();
}

enum LocationOverrideStatus { ready, notChosen, viaProxy, noCountry }

/// What the switch would do with the server in use. A pending answer counts as yes.
@riverpod
LocationOverrideStatus locationOverrideStatus(Ref ref) {
  if (!(ref.watch(mockLocationAllowedProvider).value ?? true)) {
    return LocationOverrideStatus.notChosen;
  }
  if (ref.watch(activeProxyProfileProvider).enabled) {
    return LocationOverrideStatus.viaProxy;
  }
  final servers = ref.watch(serversControllerProvider).value;
  final server = servers?.activeServer;
  final container = server?.defaultContainer;
  if (servers == null ||
      server == null ||
      container == null ||
      !(container.container?.protocol.carriesTraffic ?? false)) {
    return LocationOverrideStatus.ready;
  }
  return exitPointOf(server, container, servers.servers) == null
      ? LocationOverrideStatus.noCountry
      : LocationOverrideStatus.ready;
}
