import 'package:meta/meta.dart';

import 'traffic_rule.dart';

/// A list file as the policy records it, beside the [RuleKind.list] rule whose
/// value is [digest]. [zones] counts zones by their number of labels.
@immutable
final class RuleListFile {
  RuleListFile({
    required this.digest,
    required this.names,
    Map<int, int> zones = const {},
  }) : zones = Map<int, int>.unmodifiable({
         for (final depth in zones.keys.toList()..sort())
           if ((zones[depth] ?? 0) > 0) depth: zones[depth] ?? 0,
       });

  final String digest;
  final int names;

  /// Shallowest first.
  final Map<int, int> zones;

  int get entries => zones.values.fold(names, (sum, count) => sum + count);

  @override
  bool operator ==(Object other) =>
      other is RuleListFile &&
      other.digest == digest &&
      other.names == names &&
      _zonesText(other.zones) == _zonesText(zones);

  @override
  int get hashCode => Object.hash(digest, names, _zonesText(zones));

  static String _zonesText(Map<int, int> zones) =>
      zones.entries.map((entry) => '${entry.key}:${entry.value}').join(',');
}

/// What a list file holds, for lookups made in Dart.
@immutable
final class RuleListIndex {
  const RuleListIndex({required this.names, required this.zones});

  final Set<String> names;
  final Set<String> zones;

  /// On the scale of [TrafficRule.nameSpecificity], null when no entry holds
  /// [name], which arrives lowercased and in punycode.
  int? specificityOf(String name) => switch (entryOf(name)) {
    (:final value, :final zone) => nameSpecificityOf(value, exact: !zone),
    null => null,
  };

  /// The entry holding [name]: the name itself, or else its deepest zone.
  ({String value, bool zone})? entryOf(String name) {
    if (names.contains(name)) return (value: name, zone: false);
    for (var zone = name; ; zone = zone.substring(zone.indexOf('.') + 1)) {
      if (zones.contains(zone)) return (value: zone, zone: true);
      if (!zone.contains('.')) return null;
    }
  }
}

/// The index of the list file named by a digest, null while it is not loaded
/// or where nothing can read it.
typedef RuleListLookup = RuleListIndex? Function(String digest);

/// Whether a geosite category holds a name, false where nothing can read it.
/// A null table is the device's own.
typedef CategoryLookup = bool Function(String code, String? table, String name);

typedef RuleSets = ({RuleListLookup lists, CategoryLookup categories});
