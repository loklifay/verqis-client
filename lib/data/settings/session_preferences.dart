import 'dart:convert';

import '../../core/logging/app_logger.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/handshake_threshold.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/connection/mtu.dart';
import '../../domain/settings/app_language.dart';
import '../../domain/settings/experimental_feature.dart';
import '../../domain/settings/logging_lifetime.dart';
import '../../domain/settings/notification_parts.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/dpi_auto_name.dart';
import '../../domain/traffic/dpi_network_rungs.dart';
import '../../domain/traffic/dpi_service.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../domain/traffic/telegram_endpoints.dart';
import '../config/json_read.dart';
import '../platform/host_capabilities.dart';
import '../traffic/dpi_engine_plan.dart';
import '../traffic/dpi_network_rungs_codec.dart';
import '../traffic/dpi_strategy_codec.dart';
import '../traffic/telegram_community.dart';
import 'preference_keys.dart';
import 'preference_reader.dart';

const AppLogger _logger = AppLogger('settings');

// Shared by the window's providers and the console binary, so defaults agree.

DateTime? storedLoggingSince(PreferenceReader preferences) =>
    DateTime.tryParse(preferences.getString(loggingSinceKey) ?? '');

LoggingLifetime storedLoggingLifetime(PreferenceReader preferences) =>
    LoggingLifetime.values.asNameMap()[preferences.getString(
      loggingLifetimeKey,
    )] ??
    LoggingLifetime.standard;

/// False past the deadline too: a service of an earlier build keeps the lines
/// until the window is back to drop them.
bool storedLoggingInForce(
  PreferenceReader preferences, {
  required DateTime now,
}) {
  if (!(preferences.getBool(loggingEnabledKey) ?? false)) return false;
  final until = loggingEnd(
    storedLoggingSince(preferences),
    storedLoggingLifetime(preferences),
  );
  return until == null || now.isBefore(until);
}

int? storedMtu(PreferenceReader preferences) {
  final stored = preferences.getInt(mtuKey);
  return stored != null && isMtuSetting(stored) ? stored : null;
}

HandshakeThreshold storedHandshakeThreshold(PreferenceReader preferences) =>
    HandshakeThreshold.decode(preferences.getStringList(firstAnswersKey));

bool storedReconnect(PreferenceReader preferences) =>
    preferences.getBool(reconnectKey) ?? true;

bool storedWaitForNetwork(PreferenceReader preferences) =>
    preferences.getBool(waitForNetworkKey) ?? true;

bool storedLocalNetworkBypass(PreferenceReader preferences) =>
    preferences.getBool(localNetworkKey) ?? false;

bool storedLockScreenNotificationHidden(PreferenceReader preferences) =>
    preferences.getBool(lockScreenNotificationKey) ?? false;

bool storedLocationOverride(PreferenceReader preferences) =>
    preferences.getBool(locationOverrideKey) ?? false;

Ipv6Mode storedIpv6Mode(PreferenceReader preferences) =>
    enumNamed(Ipv6Mode.values, preferences.getString(ipv6Key)) ??
    Ipv6Mode.block;

bool storedQuietNotification(PreferenceReader preferences) =>
    preferences.getBool(quietNotificationKey) ?? false;

NotificationParts storedNotificationParts(PreferenceReader preferences) {
  const defaults = NotificationParts();
  bool flag(String key, bool fallback) => preferences.getBool(key) ?? fallback;
  return NotificationParts(
    speed: flag(notificationSpeedKey, defaults.speed),
    ping: flag(notificationPingKey, defaults.ping),
    pingSeconds: NotificationParts.boundedPingSeconds(
      preferences.getInt(notificationPingSecondsKey) ?? defaults.pingSeconds,
    ),
    sessionTime: flag(notificationSessionTimeKey, defaults.sessionTime),
    serverName: flag(notificationServerNameKey, defaults.serverName),
    protocol: flag(notificationProtocolKey, defaults.protocol),
    reconnect: flag(notificationReconnectKey, defaults.reconnect),
    nextServer: flag(notificationNextServerKey, defaults.nextServer),
    liveUpdate: flag(notificationLiveUpdateKey, defaults.liveUpdate),
  );
}

bool storedSshAsOpenSsh(PreferenceReader preferences) =>
    preferences.getBool(sshAsOpenSshKey) ?? false;

/// Off until asked for: off, a profile acts on no session and shows nowhere.
bool storedProfilesEnabled(PreferenceReader preferences) =>
    preferences.getBool(profilesEnabledKey) ?? false;

DualPathMode storedDualPath(PreferenceReader preferences) {
  final stored = preferences.getString(dualPathKey);
  return stored == null ? DualPathMode.handover : DualPathMode.of(stored);
}

DpiStrategy storedDpiStrategy(PreferenceReader preferences) {
  final stored = preferences.getString(dpiStrategyKey);
  if (stored == null) return DpiStrategy.none;
  try {
    final document = jsonDecode(stored);
    if (document is! Map<String, Object?>) return DpiStrategy.none;
    return decodeDpiStrategy(document);
  } on FormatException catch (error, stackTrace) {
    _logger.warning(
      'The stored bypass strategy is unreadable',
      error,
      stackTrace,
    );
    return DpiStrategy.none;
  }
}

/// Off where nothing could carry it out, whatever a restored backup says.
bool storedDpiBypassEnabled(PreferenceReader preferences) =>
    dpiBypassSupported && (preferences.getBool(dpiBypassEnabledKey) ?? false);

/// The protocol and port of a traffic rule, off until asked for.
bool storedRuleFlowConditions(PreferenceReader preferences) =>
    preferences.getBool(ruleFlowConditionsKey) ?? false;

bool storedBypassEverything(PreferenceReader preferences) =>
    preferences.getBool(dpiBypassEverythingKey) ?? false;

bool storedDpiAutoLearn(PreferenceReader preferences) =>
    preferences.getBool(dpiAutoLearnKey) ?? true;

bool storedStreamFakeAccepted(PreferenceReader preferences) =>
    storedExperimentalAcceptance(preferences)
        .contains(ExperimentalFeature.dpiFakeStream);

Set<ExperimentalFeature> storedExperimentalAcceptance(
  PreferenceReader preferences,
) => {
  for (final wire
      in preferences.getStringList(experimentalAcceptedKey) ?? const <String>[])
    ?ExperimentalFeature.of(wire),
};

bool storedDpiAutoStrategy(PreferenceReader preferences) =>
    preferences.getBool(dpiAutoStrategyKey) ?? false;

/// The sets of the last probe, most reliable first. Empty until one ranked
/// anything, and then the climb is the ready sets.
List<DpiStrategy> storedDpiClimbOrder(PreferenceReader preferences) {
  final stored = preferences.getString(dpiClimbOrderKey);
  if (stored == null) return const [];
  try {
    final document = jsonDecode(stored);
    if (document is! List) return const [];
    return [
      for (final entry in document)
        if (entry is Map<String, Object?>) decodeDpiStrategy(entry),
    ];
  } on FormatException catch (error, stackTrace) {
    _logger.warning('The stored climb is unreadable', error, stackTrace);
    return const [];
  }
}

List<DpiAutoName> storedDpiAutoNames(PreferenceReader preferences) => [
  for (final line
      in preferences.getStringList(dpiAutoNamesKey) ?? const <String>[])
    ...DpiAutoName.parse(line).onEveryStream(),
];

DpiNetworkRungs storedDpiNetworkRungs(PreferenceReader preferences) =>
    decodeDpiNetworkRungs(
      preferences.getStringList(dpiNetworkRungsKey) ?? const <String>[],
    );

/// Written by hand beside the learned ones, kept apart because a session
/// reports only what it learned.
List<String> storedDpiManualNames(PreferenceReader preferences) =>
    preferences.getStringList(dpiManualNamesKey) ?? const <String>[];

/// Not a [DpiService]: Telegram is reached by address, with no name to cut.
bool storedDpiTelegramRelay(PreferenceReader preferences) =>
    preferences.getBool(dpiTelegramRelayKey) ?? false;

/// Cloudflare-fronted domains tried before the direct endpoint, for networks
/// that poison DNS for `telegram.org`.
List<String> storedDpiTelegramFronting(PreferenceReader preferences) =>
    preferences.getStringList(dpiTelegramFrontingKey) ?? const [];

List<String> storedDpiTelegramWorkers(PreferenceReader preferences) =>
    preferences.getStringList(dpiTelegramWorkersKey) ?? const [];

/// Off unless asked for: a shared zone sees when Telegram is used.
bool storedDpiTelegramCommunity(PreferenceReader preferences) =>
    preferences.getBool(dpiTelegramCommunityKey) ?? false;

/// The last list that arrived, or the one this build carries.
List<String> storedTelegramCommunityDomains(PreferenceReader preferences) =>
    preferences.getStringList(dpiTelegramCommunityDomainsKey) ??
    bundledTelegramCommunity;

TelegramEndpoints storedTelegramEndpoints(PreferenceReader preferences) =>
    TelegramEndpoints(
      fronting: storedDpiTelegramFronting(preferences),
      workers: storedDpiTelegramWorkers(preferences),
      community: storedDpiTelegramCommunity(preferences)
          ? storedTelegramCommunityDomains(preferences)
          : const [],
    );

/// winws2's own arguments, Windows only. Anything the service would refuse is
/// dropped, so one bad argument does not refuse every session.
List<String> storedDpiEngineArguments(PreferenceReader preferences) => [
  for (final argument
      in preferences.getStringList(dpiEngineArgumentsKey) ?? const <String>[])
    if (dpiEngineArgumentProblem(argument) == null) argument,
];

/// A list the service would refuse is dropped whole, like an argument.
DpiEnginePorts storedDpiEnginePorts(PreferenceReader preferences) {
  List<String> read(String key) {
    final entries = preferences.getStringList(key) ?? const <String>[];
    return dpiEnginePortsFit(entries) ? entries : const [];
  }

  return (tcp: read(dpiEngineTcpPortsKey), udp: read(dpiEngineUdpPortsKey));
}

/// Unknown names from a newer build are dropped.
Set<DpiService> storedDpiServices(PreferenceReader preferences) => {
  for (final stored
      in preferences.getStringList(dpiServicesKey) ?? const <String>[])
    ?enumNamed(DpiService.values, stored),
};

AppLanguage storedLanguage(PreferenceReader preferences) =>
    enumNamed(AppLanguage.values, preferences.getString(languageKey)) ??
    AppLanguage.system;

PrivacySettings storedPrivacy(PreferenceReader preferences) {
  final known =
      preferences.getStringList(privacyKnownCategoriesKey)?.toSet() ??
      originalPrivacyCategories;
  Set<PrivacyCategory>? setUnder(String key) =>
      switch (preferences.getStringList(key)) {
        final stored? => {
          for (final category in PrivacyCategory.values)
            if (known.contains(category.name)
                ? stored.contains(category.name)
                : PrivacySettings.defaultCategories.contains(category))
              category,
        },
        null => null,
      };
  return PrivacySettings(
    enabled: preferences.getBool(privacyEnabledKey) ?? false,
    categories:
        setUnder(privacyCategoriesKey) ?? PrivacySettings.defaultCategories,
    own: setUnder(privacyOwnCategoriesKey),
  );
}
