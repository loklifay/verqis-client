import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/rule_group.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'json_read.dart';

abstract final class _KeyBoundKeys {
  static const String issuedBy = 'issuedBy';
  static const String rules = 'rules';
  static const String apps = 'apps';
  static const String appsMode = 'appsMode';

  static const String kind = 'kind';
  static const String value = 'value';
  static const String direction = 'direction';
}

Map<String, Object?> encodeKeyBoundRules(
  KeyBoundRules rules,
) => <String, Object?>{
  if (rules.issuedBy.isNotEmpty) _KeyBoundKeys.issuedBy: rules.issuedBy,
  if (rules.rules.isNotEmpty)
    _KeyBoundKeys.rules: [for (final rule in rules.rules) _encodeRule(rule)],
  if (rules.apps.isNotEmpty) ...<String, Object?>{
    _KeyBoundKeys.apps: rules.apps,
    _KeyBoundKeys.appsMode: rules.appsMode.name,
  },
};

/// Every value goes through [parseRule] so a foreign document cannot put an
/// uncanonicalizable value into the policy. An unreadable entry is dropped.
KeyBoundRules decodeKeyBoundRules(Map<String, Object?> json) => KeyBoundRules(
  rules: [
    for (final entry in readObjectList(json, _KeyBoundKeys.rules))
      if (_decodeRule(entry) case final TrafficRule rule) rule,
  ],
  apps: readStringList(json, _KeyBoundKeys.apps),
  appsMode:
      enumNamed(AppsMode.values, readString(json, _KeyBoundKeys.appsMode)) ??
      AppsMode.allExceptListed,
  issuedBy: readString(json, _KeyBoundKeys.issuedBy) ?? '',
);

Map<String, Object?> _encodeRule(TrafficRule rule) => <String, Object?>{
  _KeyBoundKeys.kind: rule.kind.name,
  _KeyBoundKeys.value: rule.value,
  _KeyBoundKeys.direction: rule.direction.name,
};

TrafficRule? _decodeRule(Map<String, Object?> json) {
  final kind = enumNamed(RuleKind.values, readString(json, _KeyBoundKeys.kind));
  if (kind == null) return null;
  return parseRule(
    kind: kind,
    value: readString(json, _KeyBoundKeys.value) ?? '',
    direction:
        enumNamed(
          RuleDirection.values,
          readString(json, _KeyBoundKeys.direction),
        ) ??
        RuleDirection.tunnel,
  );
}
