import 'package:meta/meta.dart';

import 'traffic_policy.dart';
import 'traffic_rule.dart';

/// Rules that travel inside an issued config and act on the importing device.
/// Policy, not enforcement: other clients open the same document and ignore it.
@immutable
final class KeyBoundRules {
  const KeyBoundRules({
    this.rules = const [],
    this.apps = const [],
    this.appsMode = AppsMode.allExceptListed,
    this.issuedBy = '',
  });

  static const KeyBoundRules empty = KeyBoundRules();

  final List<TrafficRule> rules;

  /// Android packages only: a desktop path from the issuing machine means
  /// nothing on the receiving one.
  final List<String> apps;

  /// Carried with [apps], or the device's own mode could invert their meaning.
  final AppsMode appsMode;

  /// Empty when the issuer did not sign.
  final String issuedBy;

  bool get isEmpty => rules.isEmpty && apps.isEmpty;

  bool get isNotEmpty => !isEmpty;

  KeyBoundRules copyWith({
    List<TrafficRule>? rules,
    List<String>? apps,
    AppsMode? appsMode,
    String? issuedBy,
  }) => KeyBoundRules(
    rules: rules ?? this.rules,
    apps: apps ?? this.apps,
    appsMode: appsMode ?? this.appsMode,
    issuedBy: issuedBy ?? this.issuedBy,
  );

  /// Replaces a rule with the same kind and value.
  KeyBoundRules withRule(TrafficRule rule) => copyWith(
    rules: [
      for (final existing in rules)
        if (existing == rule) rule else existing,
      if (!rules.contains(rule)) rule,
    ],
  );

  KeyBoundRules withoutRule(TrafficRule rule) => copyWith(
    rules: [
      for (final existing in rules)
        if (existing != rule) existing,
    ],
  );
}

/// A layer over the stored policy, never an edit of it, so removing the config
/// removes its rules. The key wins on conflicts, the default direction in force
/// stays the device's, and so do the programs of a desktop.
TrafficPolicy withKeyBoundRules(
  TrafficPolicy policy,
  KeyBoundRules key, {
  required bool onDesktop,
}) {
  final ruled = key.rules.isEmpty ? policy : _withRules(policy.underLayer, key);
  if (onDesktop || key.apps.isEmpty) return ruled;

  final apps = _apps(policy, key);
  return ruled.copyWith(
    appsEnabled: true,
    appsMode: apps.mode,
    // Already the lists in force: a key's app must not fall to a device group.
    appPackages: apps.packages,
    blockedAppPackages: policy.blockedAppsFor(onDesktop: false),
    appGroupOf: const {},
  );
}

TrafficPolicy _withRules(TrafficPolicy base, KeyBoundRules key) =>
    base.copyWith(
      rules: [
        ...key.rules,
        for (final rule in base.rules)
          if (!key.rules.contains(rule)) rule,
      ],
    );

/// Whether the key's list replaced the device's instead of joining it:
/// `VpnService` splits only one way at a time, so the key's mode wins.
bool keyOverridesApps(TrafficPolicy policy, KeyBoundRules key) =>
    key.apps.isNotEmpty &&
    policy.appsEnabled &&
    policy.activeAppPackages.isNotEmpty &&
    policy.appsMode != key.appsMode;

({AppsMode mode, List<String> packages}) _apps(
  TrafficPolicy policy,
  KeyBoundRules key,
) {
  final joins = policy.appsEnabled && policy.appsMode == key.appsMode;
  return (
    mode: key.appsMode,
    packages: [
      ...key.apps,
      if (joins)
        for (final package in policy.activeAppPackages)
          if (!key.apps.contains(package)) package,
    ],
  );
}
