import 'dart:convert';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'program_path.dart';
import 'rule_translation.dart';
import 'traffic_policy_codec.dart';

/// [standard] with [profile]'s own sections in place. The device part stays,
/// and an app the device blocks leaves the profile's list: the block wins.
TrafficPolicy policyUnder(TrafficPolicy standard, SettingsProfile? profile) {
  if (profile == null) return standard;
  final session = profile.over(standard.session);
  final blockedPackages = standard.blockedAppPackages.toSet();
  final blockedPaths = {
    for (final path in standard.blockedAppPaths) programKey(path),
  };
  final apps = session.apps;
  return TrafficPolicy.of(
    device: standard.device,
    session: SessionPolicy(
      rules: session.rules,
      dns: session.dns,
      apps: SessionApps(
        appsEnabled: apps.appsEnabled,
        appsMode: apps.appsMode,
        appPackages: [
          for (final app in apps.appPackages)
            if (!blockedPackages.contains(app)) app,
        ],
        appPaths: [
          for (final path in apps.appPaths)
            if (!blockedPaths.contains(programKey(path))) path,
        ],
        strictSplitTunnel: apps.strictSplitTunnel,
      ),
    ),
  );
}

/// The rules a session on [server] routes by: [policy], its profile in place,
/// over the provider's accepted set, with the key's laid over both.
TrafficPolicy rulesInEffect(
  TrafficPolicy policy, {
  required Server? server,
  required bool flowConditions,
  required List<TrafficRule> providerRules,
  required bool onDesktop,
  required bool routesNames,
}) => withKeyBoundRules(
  withProviderRules(
    withActingResolverDirections(
      flowConditions ? policy : policy.withoutFlowConditions,
      protocol: server?.defaultContainer?.container?.protocol,
      onDesktop: onDesktop,
      routesNames: routesNames,
    ),
    providerRules,
  ),
  server?.defaultContainer?.keyBoundRules ?? KeyBoundRules.empty,
  onDesktop: onDesktop,
);

/// What the settings screens show of [profile]. Raw, unlike [policyUnder]: an
/// edit sees the profile's lists as they are.
TrafficPolicy profileView(TrafficPolicy standard, SettingsProfile profile) =>
    TrafficPolicy.of(
      device: standard.device,
      session: profile.over(standard.session),
    );

/// An edit under a profile: its own sections, and the device part that goes to
/// the standard policy, null where the edit left it as it was.
typedef ProfileRevision = ({SettingsProfile profile, DevicePolicy? device});

/// [change] made under [profile], null where it changed nothing. A section the
/// profile takes from the standard settings refuses the change: it would have
/// nowhere to be kept.
Result<ProfileRevision?> reviseUnder(
  TrafficPolicy standard,
  SettingsProfile profile,
  TrafficPolicy Function(TrafficPolicy policy) change,
) {
  final view = profileView(standard, profile);
  final updated = change(view);
  if (identical(updated, view)) return const Result.success(null);
  final SessionPolicy(:rules, :apps, :dns) = updated.session;
  final before = view.session;
  if ((profile.rules == null &&
          _edited(before.rules, rules, encodeSessionRules)) ||
      (profile.apps == null && _edited(before.apps, apps, encodeSessionApps)) ||
      (profile.dns == null && _edited(before.dns, dns, encodeSessionDns))) {
    return const Result.failure(
      ProfileFailure(ProfileFailureReason.sectionInherited),
    );
  }
  return Result.success((
    profile: profile.copyWith(
      rules: profile.rules == null ? null : rules,
      apps: profile.apps == null ? null : apps,
      dns: profile.dns == null ? null : dns,
    ),
    device: _edited(view.device, updated.device, encodeDevicePolicy)
        ? updated.device
        : null,
  ));
}

bool _edited<T extends Object>(
  T before,
  T after,
  Map<String, Object?> Function(T section) encode,
) =>
    !identical(before, after) &&
    jsonEncode(encode(before)) != jsonEncode(encode(after));

/// Settings not stored yet, each null where the stored one stands. The profile
/// takes the place of the stored one under its id.
typedef UnstoredSettings = ({
  TrafficPolicy? standard,
  SettingsProfile? profile,
});

/// What a change under [profile], or to the standard settings without one,
/// would leave stored.
Result<UnstoredSettings> unstoredAfter(
  TrafficPolicy standard,
  SettingsProfile? profile,
  TrafficPolicy Function(TrafficPolicy policy) change,
) {
  if (profile == null) {
    return Result.success((standard: change(standard), profile: null));
  }
  return switch (reviseUnder(standard, profile, change)) {
    Failure(:final failure) => Result.failure(failure),
    Success(value: null) => const Result.success((
      standard: null,
      profile: null,
    )),
    Success(value: (profile: final revised, :final device)?) => Result.success((
      standard: device == null
          ? null
          : TrafficPolicy.of(device: device, session: standard.session),
      profile: revised,
    )),
  };
}

/// The profile a session on [server] runs under. A chain set up on the entry's
/// container takes the exit's, as rules such as «all but one country» follow
/// where the traffic leaves. An exit the list no longer holds leaves the entry's.
SettingsProfile? sessionProfile(
  SettingsProfiles profiles,
  ServerCatalog catalog,
  Server server, {
  String? containerName,
}) {
  final container = containerName == null
      ? server.defaultContainer
      : server.containers
            .where((container) => container.containerName == containerName)
            .firstOrNull;
  final exit = container?.multihopExit?.serverId;
  final anchor = exit != null && catalog.serverIds.contains(exit)
      ? exit
      : server.id;
  return profiles.forServer(anchor, groupId: catalog.groupOf(anchor)?.id);
}
