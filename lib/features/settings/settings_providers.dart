import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/config/json_read.dart';
import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/platform/haptics.dart';
import '../../data/platform/live_updates.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/settings/cached_preference_reader.dart';
import '../../data/settings/preference_keys.dart';
import '../../data/settings/preference_reader.dart';
import '../../data/settings/session_preferences.dart';
import '../../data/traffic/dpi_engine_plan.dart';
import '../../data/traffic/dpi_strategy_codec.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/freeze_probe_host.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/settings/app_language.dart';
import '../../domain/settings/experimental_feature.dart';
import '../../domain/settings/logging_lifetime.dart';
import '../../domain/settings/notification_parts.dart';
import '../../domain/traffic/dpi_service.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../domain/traffic/telegram_relay.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../data/settings/preference_writes.dart';

export '../../domain/settings/app_language.dart';
export '../../domain/settings/logging_lifetime.dart';

part 'settings_providers.g.dart';

extension AppLanguageLocale on AppLanguage {
  /// What `MaterialApp.locale` is given. Null follows the system.
  Locale? get locale {
    final code = languageCode;
    return code == null ? null : Locale(code);
  }
}

const Set<String> settingsPreferenceKeys = <String>{
  sessionPortKey,
  dpiBypassEnabledKey,
  ruleFlowConditionsKey,
  dpiStrategyKey,
  dpiBypassEverythingKey,
  dpiAutoLearnKey,
  dpiAutoStrategyKey,
  dpiClimbOrderKey,
  dpiServicesKey,
  dpiTelegramRelayKey,
  dpiTelegramFrontingKey,
  dpiTelegramWorkersKey,
  dpiTelegramCommunityKey,
  dpiTelegramPortKey,
  dpiEngineArgumentsKey,
  dpiEngineTcpPortsKey,
  dpiEngineUdpPortsKey,
  loggingEnabledKey,
  loggingSinceKey,
  loggingLifetimeKey,
  loggingSizeLimitKey,
  autoConnectKey,
  languageKey,
  _languageUnconfirmedKey,
  mtuKey,
  reconnectKey,
  waitForNetworkKey,
  fallbackKey,
  freezeProbeHostKey,
  localNetworkKey,
  ipv6Key,
  quietNotificationKey,
  notificationSpeedKey,
  notificationPingKey,
  notificationPingSecondsKey,
  notificationSessionTimeKey,
  notificationServerNameKey,
  notificationProtocolKey,
  notificationReconnectKey,
  notificationNextServerKey,
  notificationLiveUpdateKey,
  hapticsKey,
  linkActionsKey,
  dualPathKey,
  sshAsOpenSshKey,
  subscriptionRemindersKey,
  profilesEnabledKey,
  experimentalAcceptedKey,
};

/// The bound of the tunnel's log file on Android, the old lines going first.
/// Larger ones are not offered: the screen and a snapshot read the whole file
/// into one text.
enum LogSizeLimit {
  halfMegabyte(512 * 1024),
  megabyte(1024 * 1024),
  twoMegabytes(2 * 1024 * 1024),
  fiveMegabytes(5 * 1024 * 1024);

  const LogSizeLimit(this.bytes);

  final int bytes;

  static const LogSizeLimit standard = twoMegabytes;
}

const AppLogger _logger = AppLogger('settings');

PreferenceReader _reader(Ref ref) =>
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider));

T _storedChoice<T extends Enum>(
  Ref ref,
  String key,
  List<T> values,
  T fallback,
) {
  final stored = ref.watch(sharedPreferencesProvider).getString(key);
  return values.asNameMap()[stored] ?? fallback;
}

/// Null while the switch is off, whatever stamp is stored: a process can die
/// between the two writes.
@Riverpod(keepAlive: true)
DateTime? loggingSince(Ref ref) {
  if (!ref.watch(loggingEnabledControllerProvider)) return null;
  return storedLoggingSince(_reader(ref));
}

/// Null while the log is off, unstamped, or kept with no end.
@Riverpod(keepAlive: true)
DateTime? loggingUntil(Ref ref) {
  final since = ref.watch(loggingSinceProvider);
  return loggingEnd(since, ref.watch(loggingLifetimeControllerProvider));
}

@Riverpod(keepAlive: true)
class LoggingLifetimeController extends _$LoggingLifetimeController {
  @override
  LoggingLifetime build() => storedLoggingLifetime(_reader(ref));

  /// A log already on starts the new lifetime now, so a shorter one never cuts
  /// it off on the spot.
  Future<void> set(LoggingLifetime lifetime) async {
    if (state == lifetime) return;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(loggingLifetimeKey, lifetime.name);
    state = lifetime;
    await ref.read(loggingEnabledControllerProvider.notifier)._restart();
    // Here: the stamp watches the switch, whose controller may not reach it.
    ref.invalidate(loggingSinceProvider);
  }
}

@Riverpod(keepAlive: true)
class LogSizeLimitController extends _$LogSizeLimitController {
  @override
  LogSizeLimit build() => _storedChoice(
    ref,
    loggingSizeLimitKey,
    LogSizeLimit.values,
    LogSizeLimit.standard,
  );

  /// Told even with the log off: the tunnel trims what it already holds.
  Future<void> set(LogSizeLimit limit) async {
    if (state == limit) return;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(loggingSizeLimitKey, limit.name);
    state = limit;
    await ref.read(loggingEnabledControllerProvider.notifier)._retell();
  }
}

/// One switch for the app's in-memory log and the tunnel's file.
@Riverpod(keepAlive: true)
class LoggingEnabledController extends _$LoggingEnabledController {
  @override
  bool build() {
    final enabled =
        ref.watch(sharedPreferencesProvider).getBool(loggingEnabledKey) ??
        false;
    AppLogger.enabled = enabled;
    return enabled;
  }

  /// The stamp is written before the state, or a rebuild reading [since] would
  /// show the previous date.
  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    AppLogger.enabled = enabled;
    if (!enabled) AppLogger.clearRecent();

    final preferences = ref.read(sharedPreferencesProvider);
    final now = DateTime.now();
    await preferences.persistBool(loggingEnabledKey, enabled);
    if (enabled) {
      await preferences.persistString(loggingSinceKey, now.toIso8601String());
    } else {
      await preferences.forget(loggingSinceKey);
    }

    state = enabled;
    await _tell(enabled: enabled, since: now);
  }

  Future<void> _restart() async {
    if (!state) return;
    final now = DateTime.now();
    await ref
        .read(sharedPreferencesProvider)
        .persistString(loggingSinceKey, now.toIso8601String());
    await _tell(enabled: true, since: now);
  }

  Future<void> _retell() =>
      _tell(enabled: state, since: _since ?? DateTime.now());

  /// The deadline goes with the switch: the tunnel's process may outlive this
  /// one, or start without it, and stops writing by itself.
  Future<void> _tell({required bool enabled, required DateTime since}) async {
    final until = enabled
        ? loggingEnd(since, ref.read(loggingLifetimeControllerProvider))
        : null;
    AppLogger.enabledUntil = until;
    await ref
        .read(tunnelChannelProvider)
        .setSaveLogs(
          enabled: enabled,
          until: until,
          sizeLimit: ref.read(logSizeLimitControllerProvider).bytes,
        );
  }

  DateTime? get _since => storedLoggingSince(
    CachedPreferenceReader(ref.read(sharedPreferencesProvider)),
  );

  /// At start, on every return of the window and at the deadline. A switch on since before
  /// this setting existed starts its lifetime now. One still within it hands
  /// the deadline on again, for a process that took the switch without one.
  Future<void> expireIfStale() async {
    if (!state) return;

    final enabledAt = _since;
    if (enabledAt == null) {
      final now = DateTime.now();
      await ref
          .read(sharedPreferencesProvider)
          .persistString(loggingSinceKey, now.toIso8601String());
      await _tell(enabled: true, since: now);
      return;
    }
    final until = loggingEnd(
      enabledAt,
      ref.read(loggingLifetimeControllerProvider),
    );
    if (until == null || DateTime.now().isBefore(until)) {
      await _tell(enabled: true, since: enabledAt);
      return;
    }

    _logger.info('The log has outlived its lifetime; dropping it');
    await set(enabled: false);
    try {
      await ref.read(tunnelChannelProvider).expireLogs(until);
    } on AppFailure catch (failure) {
      _logger.failure('The log past its lifetime was not dropped', failure);
    }
  }
}

/// Null keeps the config's own. One value for all servers: MTU is a property of
/// the path, which starts at this device.
@Riverpod(keepAlive: true)
class MtuController extends _$MtuController {
  @override
  int? build() => storedMtu(_reader(ref));

  Future<void> set(int? value) async {
    if (state == value) return;
    state = value;
    final preferences = ref.read(sharedPreferencesProvider);
    if (value == null) {
      await preferences.forget(mtuKey);
    } else {
      await preferences.persistInt(mtuKey, value);
    }
  }
}

/// Off hides the whole feature, the stored rules stay.
@Riverpod(keepAlive: true)
class DpiBypassEnabledController extends _$DpiBypassEnabledController {
  @override
  bool build() => storedDpiBypassEnabled(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(dpiBypassEnabledKey, enabled);
  }
}

/// Off hides the protocol and port of a rule, the stored rules stay and stop
/// acting.
@Riverpod(keepAlive: true)
class RuleFlowConditionsController extends _$RuleFlowConditionsController {
  @override
  bool build() => storedRuleFlowConditions(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(ruleFlowConditionsKey, enabled);
  }
}

/// One strategy for the application: it describes the box in the middle of
/// this network, which is the same for every name behind it.
@Riverpod(keepAlive: true)
class DpiStrategyController extends _$DpiStrategyController {
  @override
  DpiStrategy build() => storedDpiStrategy(_reader(ref));

  /// Whether the disk kept [value]. The session is handed only what it kept.
  Future<bool> set(DpiStrategy value) async {
    if (state == value) return true;
    final preferences = ref.read(sharedPreferencesProvider);
    final kept = value.isEmpty
        ? await preferences.keepRemoved(dpiStrategyKey)
        : await preferences.keepString(
            dpiStrategyKey,
            jsonEncode(encodeDpiStrategy(value)),
          );
    if (kept && ref.mounted) state = value;
    return kept;
  }
}

/// What the last probe ranked, which the climb walks in place of the ready sets.
@Riverpod(keepAlive: true)
class DpiClimbOrderController extends _$DpiClimbOrderController {
  @override
  List<DpiStrategy> build() => storedDpiClimbOrder(_reader(ref));

  Future<void> set(List<DpiStrategy> ranked) async {
    if (listEquals(state, ranked)) return;
    state = List.unmodifiable(ranked);
    await ref
        .read(sharedPreferencesProvider)
        .persistString(
          dpiClimbOrderKey,
          jsonEncode([
            for (final strategy in ranked) encodeDpiStrategy(strategy),
          ]),
        );
  }
}

/// Off by default: the cut is paid on every handshake.
@Riverpod(keepAlive: true)
class DpiBypassEverythingController extends _$DpiBypassEverythingController {
  @override
  bool build() => storedBypassEverything(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(dpiBypassEverythingKey, enabled);
  }
}

/// Off by default: a failing name climbs the sets at the cost of a few more
/// dead handshakes.
@Riverpod(keepAlive: true)
class DpiAutoStrategyController extends _$DpiAutoStrategyController {
  @override
  bool build() => storedDpiAutoStrategy(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(dpiAutoStrategyKey, enabled);
  }
}

@Riverpod(keepAlive: true)
class DpiAutoLearnController extends _$DpiAutoLearnController {
  @override
  bool build() => storedDpiAutoLearn(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(dpiAutoLearnKey, enabled);
  }
}

/// None on by default: a device behind no censor pays nothing for them.
@Riverpod(keepAlive: true)
class DpiServicesController extends _$DpiServicesController {
  @override
  Set<DpiService> build() => storedDpiServices(_reader(ref));

  Future<void> set(DpiService service, {required bool enabled}) async {
    final next = {...state};
    if (enabled ? !next.add(service) : !next.remove(service)) return;
    state = next;
    await ref.read(sharedPreferencesProvider).persistStringList(
      dpiServicesKey,
      [for (final service in state) service.name],
    );
  }
}

/// A switch of its own: Telegram is reached by address, with no name to cut.
@Riverpod(keepAlive: true)
class DpiTelegramRelayController extends _$DpiTelegramRelayController {
  @override
  bool build() => storedDpiTelegramRelay(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(dpiTelegramRelayKey, enabled);
  }
}

/// For networks that poison DNS for `telegram.org`: a `kwsN.<base>` on a
/// Cloudflare zone resolves to an edge and carries the same WebSocket.
@Riverpod(keepAlive: true)
class DpiTelegramFrontingController extends _$DpiTelegramFrontingController {
  @override
  List<String> build() => storedDpiTelegramFronting(_reader(ref));

  Future<void> set(List<String> domains) async {
    final cleaned = _hosts(domains);
    if (listEquals(cleaned, state)) return;
    state = cleaned;
    await ref
        .read(sharedPreferencesProvider)
        .persistStringList(dpiTelegramFrontingKey, cleaned);
  }
}

/// Hosts of the person's own Cloudflare Worker, which opens the datacenter
/// the relay names to it.
@Riverpod(keepAlive: true)
class DpiTelegramWorkersController extends _$DpiTelegramWorkersController {
  @override
  List<String> build() => storedDpiTelegramWorkers(_reader(ref));

  Future<void> set(List<String> hosts) async {
    final cleaned = _hosts(hosts);
    if (listEquals(cleaned, state)) return;
    state = cleaned;
    await ref
        .read(sharedPreferencesProvider)
        .persistStringList(dpiTelegramWorkersKey, cleaned);
  }
}

@Riverpod(keepAlive: true)
class DpiTelegramCommunityController extends _$DpiTelegramCommunityController {
  @override
  bool build() => storedDpiTelegramCommunity(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(dpiTelegramCommunityKey, enabled);
  }
}

/// Kept apart from [settingsPreferenceKeys]: a reset of the settings must not
/// change what Telegram was pointed at.
const Set<String> telegramRelayCredentialKeys = <String>{
  dpiTelegramUserKey,
  dpiTelegramPasswordKey,
};

/// Desktop: the loopback port the service relays Telegram on.
@Riverpod(keepAlive: true)
class DpiTelegramPortController extends _$DpiTelegramPortController {
  @override
  TelegramRelayPort build() {
    final preferences = ref.watch(sharedPreferencesProvider);
    return TelegramRelayPort(
      port:
          preferences.getInt(dpiTelegramPortKey) ??
          TelegramRelayPort.defaultPort,
      user: preferences.getString(dpiTelegramUserKey) ?? '',
      password: preferences.getString(dpiTelegramPasswordKey) ?? '',
    );
  }

  /// Makes up the credentials the first time: Telegram takes them from the
  /// link and nobody types them.
  Future<void> ensureCredentials() async {
    if (state.hasCredentials) return;
    final next = TelegramRelayPort(
      port: state.port,
      user: 'telegram',
      password: newSecret(24),
    );
    state = next;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistString(dpiTelegramUserKey, next.user);
    await preferences.persistString(dpiTelegramPasswordKey, next.password);
  }

  Future<void> setPort(int port) async {
    if (port == state.port || port < 1 || port > 65535) return;
    state = TelegramRelayPort(
      port: port,
      user: state.user,
      password: state.password,
    );
    await ref
        .read(sharedPreferencesProvider)
        .persistInt(dpiTelegramPortKey, port);
  }
}

List<String> _hosts(List<String> typed) => [
  for (final host in typed)
    if (host.trim().isNotEmpty) host.trim().toLowerCase(),
];

/// winws2's own arguments for the names written by hand, Windows only. The
/// screen stores only what the service will take.
@Riverpod(keepAlive: true)
class DpiEngineArgumentsController extends _$DpiEngineArgumentsController {
  @override
  List<String> build() => storedDpiEngineArguments(_reader(ref));

  Future<void> set(List<String> arguments) async {
    if (listEquals(arguments, state)) return;
    state = arguments;
    await ref
        .read(sharedPreferencesProvider)
        .persistStringList(dpiEngineArgumentsKey, arguments);
  }
}

/// Windows only, beside the arguments. The screen stores only lists the
/// service will take.
@Riverpod(keepAlive: true)
class DpiEnginePortsController extends _$DpiEnginePortsController {
  @override
  DpiEnginePorts build() => storedDpiEnginePorts(_reader(ref));

  Future<void> set(DpiEnginePorts ports) async {
    if (listEquals(ports.tcp, state.tcp) && listEquals(ports.udp, state.udp)) {
      return;
    }
    state = ports;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistStringList(dpiEngineTcpPortsKey, ports.tcp);
    await preferences.persistStringList(dpiEngineUdpPortsKey, ports.udp);
  }
}

/// Off by default: it may move the tunnel to another exit, and the walk takes
/// minutes where one attempt takes seconds.
@Riverpod(keepAlive: true)
class ConnectionFallbackEnabledController
    extends _$ConnectionFallbackEnabledController {
  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(fallbackKey) ?? false;

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref.read(sharedPreferencesProvider).persistBool(fallbackKey, enabled);
  }
}

/// [FreezeProbeHost.gstatic] by default: the server check already asks it.
@Riverpod(keepAlive: true)
class FreezeProbeHostController extends _$FreezeProbeHostController {
  @override
  FreezeProbeHost build() =>
      enumNamed(
        FreezeProbeHost.values,
        ref.watch(sharedPreferencesProvider).getString(freezeProbeHostKey),
      ) ??
      FreezeProbeHost.gstatic;

  Future<void> select(FreezeProbeHost host) async {
    if (state == host) return;
    state = host;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(freezeProbeHostKey, host.name);
  }
}

/// On Windows the service raises the tunnel again once addresses settle: XRay
/// binds its uplink to an interface and does not roam like WireGuard.
@Riverpod(keepAlive: true)
class ReconnectController extends _$ReconnectController {
  @override
  bool build() => storedReconnect(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(reconnectKey, enabled);
  }
}

/// The service holds a start until an adapter carries a default route: an
/// adapter raised first gets in the way of joining the network. Windows only.
@Riverpod(keepAlive: true)
class WaitForNetworkController extends _$WaitForNetworkController {
  @override
  bool build() => storedWaitForNetwork(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(waitForNetworkKey, enabled);
  }
}

/// A foreground service cannot drop its notification, so this moves it to a
/// minimum-importance channel.
@Riverpod(keepAlive: true)
class QuietNotificationController extends _$QuietNotificationController {
  @override
  bool build() => storedQuietNotification(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(quietNotificationKey, enabled);
  }
}

/// Travels with the session's config, which a running session takes at once.
@Riverpod(keepAlive: true)
class NotificationPartsController extends _$NotificationPartsController {
  @override
  NotificationParts build() => storedNotificationParts(_reader(ref));

  Future<void> set(NotificationParts next) async {
    final before = state;
    if (before == next) return;
    state = next;
    final preferences = ref.read(sharedPreferencesProvider);
    await Future.wait([
      if (next.speed != before.speed)
        preferences.persistBool(notificationSpeedKey, next.speed),
      if (next.ping != before.ping)
        preferences.persistBool(notificationPingKey, next.ping),
      if (next.pingSeconds != before.pingSeconds)
        preferences.persistInt(notificationPingSecondsKey, next.pingSeconds),
      if (next.sessionTime != before.sessionTime)
        preferences.persistBool(notificationSessionTimeKey, next.sessionTime),
      if (next.serverName != before.serverName)
        preferences.persistBool(notificationServerNameKey, next.serverName),
      if (next.protocol != before.protocol)
        preferences.persistBool(notificationProtocolKey, next.protocol),
      if (next.reconnect != before.reconnect)
        preferences.persistBool(notificationReconnectKey, next.reconnect),
      if (next.nextServer != before.nextServer)
        preferences.persistBool(notificationNextServerKey, next.nextServer),
      if (next.liveUpdate != before.liveUpdate)
        preferences.persistBool(notificationLiveUpdateKey, next.liveUpdate),
    ]);
  }
}

/// Null where it cannot be told.
@riverpod
Future<bool?> notificationLiveUpdateSupported(Ref ref) =>
    liveUpdatesSupported();

/// Read by every SSH connection as it opens, so a change needs no restart.
@Riverpod(keepAlive: true)
class SshAsOpenSshController extends _$SshAsOpenSshController {
  @override
  bool build() => storedSshAsOpenSsh(_reader(ref));

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(sshAsOpenSshKey, enabled);
  }
}

/// On by default: a subscription that ends unnoticed takes the servers with it.
@Riverpod(keepAlive: true)
class SubscriptionRemindersController
    extends _$SubscriptionRemindersController {
  @override
  bool build() => _reader(ref).getBool(subscriptionRemindersKey) ?? true;

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(subscriptionRemindersKey, enabled);
  }
}

/// A desktop has nothing to answer with: `HapticFeedback` there does nothing.
@Riverpod(keepAlive: true)
bool hapticsSupported(Ref ref) => Platform.isAndroid || Platform.isIOS;

@Riverpod(keepAlive: true)
class HapticsController extends _$HapticsController {
  @override
  bool build() => _reader(ref).getBool(hapticsKey) ?? true;

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref.read(sharedPreferencesProvider).persistBool(hapticsKey, enabled);
  }

  void play(AppHaptic haptic) {
    if (!state || !ref.read(hapticsSupportedProvider)) return;
    unawaited(vibrate(haptic));
  }
}

/// Whether a `verqis://` link may ask to run a command. Each one still asks.
@Riverpod(keepAlive: true)
class LinkActionsController extends _$LinkActionsController {
  @override
  bool build() => _reader(ref).getBool(linkActionsKey) ?? true;

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(linkActionsKey, enabled);
  }
}

@Riverpod(keepAlive: true)
class LocalNetworkController extends _$LocalNetworkController {
  @override
  bool build() => storedLocalNetworkBypass(_reader(ref));

  /// A value the disk refused is not kept: the strict kill switch is changed
  /// beside this one and has to know whether to change back.
  Future<Result<void>> set({required bool enabled}) async {
    if (state == enabled) return const Result.success(null);
    final before = state;
    state = enabled;
    final kept = await ref
        .read(sharedPreferencesProvider)
        .keepBool(localNetworkKey, enabled);
    if (kept) return const Result.success(null);
    if (ref.mounted) state = before;
    return const Result.failure(
      StorageFailure(StorageFailureReason.writeFailed),
    );
  }
}

/// [Ipv6Mode.block] by default: server configs claim `::/0` with no address of
/// that family.
@Riverpod(keepAlive: true)
class Ipv6ModeController extends _$Ipv6ModeController {
  @override
  Ipv6Mode build() => storedIpv6Mode(_reader(ref));

  Future<void> select(Ipv6Mode mode) async {
    if (state == mode) return;
    state = mode;
    await ref.read(sharedPreferencesProvider).persistString(ipv6Key, mode.name);
  }
}

/// Android only: on Windows the socket under the engine is created by a file
/// this project does not own.
@Riverpod(keepAlive: true)
class DualPathController extends _$DualPathController {
  @override
  DualPathMode build() => storedDualPath(_reader(ref));

  Future<void> select(DualPathMode mode) async {
    if (state == mode) return;
    state = mode;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(dualPathKey, mode.wire);
  }
}

/// Reset with the rest of the settings and never otherwise: a repeated
/// question stops being read.
@Riverpod(keepAlive: true)
class ExperimentalAcceptanceController
    extends _$ExperimentalAcceptanceController {
  @override
  Set<ExperimentalFeature> build() =>
      storedExperimentalAcceptance(_reader(ref));

  Future<void> accept(ExperimentalFeature feature) async {
    if (state.contains(feature)) return;
    state = {...state, feature};
    await ref.read(sharedPreferencesProvider).persistStringList(
      experimentalAcceptedKey,
      [for (final accepted in state) accepted.wire],
    );
  }
}

@Riverpod(keepAlive: true)
class AutoConnectController extends _$AutoConnectController {
  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(autoConnectKey) ?? false;

  /// Hands this side's choice to the platform, whose copy can drift after a
  /// data clear, a restore or a reset. One call at a time, each with the choice
  /// as it stands by then, so the last one told is the newest.
  Future<void> apply() => _telling = _telling.then((_) => _tell());

  Future<void> _telling = Future<void>.value();

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(autoConnectKey, enabled);
    await apply();
  }

  /// Only Android keeps a copy, for the receiver that returns the tunnel after
  /// a reboot. A refusal is retried by the next start.
  Future<void> _tell() async {
    if (!ref.mounted) return;
    var taken = false;
    try {
      taken = await ref
          .read(systemChannelProvider)
          .setAutoConnect(enabled: state);
    } on AppFailure catch (failure) {
      _logger.failure('The platform did not take the autoconnect', failure);
    }
    if (defaultTargetPlatform != TargetPlatform.android || !ref.mounted) return;
    if (!taken) {
      _logger.warning('The boot receiver keeps its older autoconnect');
    }
    ref.read(autoConnectRefusedProvider.notifier).report(refused: !taken);
  }
}

/// Whether the boot receiver refused the last choice it was told, as opposed
/// to what was chosen.
@Riverpod(keepAlive: true)
class AutoConnectRefused extends _$AutoConnectRefused {
  @override
  bool build() => false;

  void report({required bool refused}) => state = refused;
}

/// Set while the stored language has not reached the platform, so a start
/// after a refused hand-over does not take the platform's older one back.
const String _languageUnconfirmedKey = 'app.languageUnconfirmed';

@Riverpod(keepAlive: true)
class LanguageController extends _$LanguageController {
  @override
  AppLanguage build() {
    final language = storedLanguage(_reader(ref));
    _unconfirmed =
        ref.watch(sharedPreferencesProvider).getBool(_languageUnconfirmedKey) ??
            false
        ? language
        : null;
    return language;
  }

  int _choices = 0;

  /// A choice the platform has not taken yet: what it reports until then is
  /// older than this side's.
  AppLanguage? _unconfirmed;

  /// Where the system keeps a per-application language, a choice made there
  /// while away wins. Elsewhere the platform is handed this side's choice.
  Future<void> apply() async {
    if (_unconfirmed != null) {
      await _handOver(state);
      return;
    }
    final system = ref.read(systemChannelProvider);
    final choices = _choices;
    try {
      final kept = await system.appLanguage();
      if (kept == null) {
        await system.setAppLanguage(state.languageCode);
        return;
      }
      // A choice made here while the system answered is newer than its answer.
      if (_choices != choices) return;
      final language = AppLanguage.ofCode(kept.languageCode);
      if (language == state) return;
      state = language;
      await _persist(language);
    } on AppFailure catch (failure) {
      _logger.failure('The platform would not settle the language', failure);
    }
  }

  Future<void> select(AppLanguage language) async {
    if (state == language && _unconfirmed == null) return;
    _choices++;
    _unconfirmed = language;
    state = language;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistBool(_languageUnconfirmedKey, true);
    await _persist(language);
    await _handOver(language);
  }

  Future<void> _handOver(AppLanguage language) async {
    try {
      await ref
          .read(systemChannelProvider)
          .setAppLanguage(language.languageCode);
      if (_unconfirmed != language) return;
      _unconfirmed = null;
      await ref.read(sharedPreferencesProvider).forget(_languageUnconfirmedKey);
    } on AppFailure catch (failure) {
      _logger.failure('The platform would not take the language', failure);
    }
  }

  Future<void> _persist(AppLanguage language) async {
    await ref
        .read(sharedPreferencesProvider)
        .persistString(languageKey, language.name);
  }
}
