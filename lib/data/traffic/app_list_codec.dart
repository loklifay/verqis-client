import 'dart:convert';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../backup/backup_codec.dart';
import '../config/json_read.dart';
import 'traffic_policy_codec.dart';

const String appListFileName = 'verqis-apps.json';

/// A null [mode] means the file does not say, and the screen's mode stays.
/// The blocked lists are the blocking screen's half.
typedef AppListChoice = ({
  AppsMode? mode,
  List<String> packages,
  List<String> paths,
  List<String> blockedPackages,
  List<String> blockedPaths,
  Map<String, AppBlockNetwork> blockedNetworks,
  List<AppGroup> groups,
  Map<String, String> groupOf,
});

/// In the policy's own keys, so the file is a slice of a backup. Each screen
/// writes its own list: the split one with its [mode], the blocking one
/// without.
String encodeAppList({
  AppsMode? mode,
  List<String> packages = const [],
  List<String> paths = const [],
  List<String> blockedPackages = const [],
  List<String> blockedPaths = const [],
  Map<String, AppBlockNetwork> blockedNetworks = const {},
  List<AppGroup> groups = const [],
  Map<String, String> groupOf = const {},
}) {
  final policy = encodeTrafficPolicy(
    TrafficPolicy(
      blockedAppPackages: blockedPackages,
      blockedAppNetworks: blockedNetworks,
      appGroups: groups,
      appGroupOf: groupOf,
    ),
  );
  return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    if (mode != null) ...{
      PolicyKeys.appsMode: mode.name,
      PolicyKeys.appPackages: packages,
      PolicyKeys.appPaths: paths,
    },
    if (blockedPackages.isNotEmpty)
      PolicyKeys.blockedAppPackages: blockedPackages,
    if (blockedPaths.isNotEmpty) PolicyKeys.blockedAppPaths: blockedPaths,
    PolicyKeys.blockedAppNetworks: ?policy[PolicyKeys.blockedAppNetworks],
    if (groups.isNotEmpty) ...{
      PolicyKeys.appGroups: policy[PolicyKeys.appGroups],
      PolicyKeys.appGroupOf: groupOf,
    },
  });
}

/// Reads this screen's file, a whole backup, or the original's settings file.
/// The lists are left to the policy codec, which knows every older layout.
Result<AppListChoice> decodeAppList(String text) {
  final decoded = decodeJsonObject(text);
  if (decoded == null) {
    return const Failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  if (decoded.containsKey(BackupKeys.envelope)) {
    return const Failure(ConfigFailure(ConfigFailureReason.passphraseRequired));
  }

  final apps = decoded.containsKey(PolicyKeys.policy)
      ? readObject(decoded, PolicyKeys.policy)
      : decoded;
  final policy = _namesApps(apps)
      ? decodeTrafficPolicy(apps)
      : decodeLegacyPolicy(decoded);

  return Success((
    mode: _statedMode(apps) ?? _legacyMode(decoded),
    packages: policy.appPackages,
    paths: policy.appPaths,
    blockedPackages: policy.blockedAppPackages,
    blockedPaths: policy.blockedAppPaths,
    blockedNetworks: policy.blockedAppNetworks,
    groups: policy.appGroups,
    groupOf: policy.appGroupOf,
  ));
}

bool _namesApps(Map<String, Object?> json) =>
    json.containsKey(PolicyKeys.appPackages) ||
    json.containsKey(PolicyKeys.appPaths) ||
    json.containsKey(PolicyKeys.blockedAppPackages) ||
    json.containsKey(PolicyKeys.blockedAppPaths) ||
    json.containsKey(PolicyKeys.legacyApps);

/// Never [AppsMode.all]: no screen offers it, so none could take it back.
AppsMode? _statedMode(Map<String, Object?> json) {
  final named = readString(json, PolicyKeys.appsMode);
  for (final mode in const [AppsMode.onlyListed, AppsMode.allExceptListed]) {
    if (mode.name == named) return mode;
  }
  return null;
}

AppsMode? _legacyMode(Map<String, Object?> json) =>
    switch (readInt(json, LegacyPolicyKeys.appsRouteMode)) {
      1 => AppsMode.onlyListed,
      0 => AppsMode.allExceptListed,
      _ => null,
    };
