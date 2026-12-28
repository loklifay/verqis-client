import 'dart:isolate';
import 'dart:typed_data';

import '../../core/logging/app_logger.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../geo/geo_store.dart';
import '../geo/geo_table_format.dart';
import '../geo/provider_geo_store.dart';
import 'rule_list_index.dart';

const AppLogger _logger = AppLogger('rules');

/// The bytes of a `geosite.dat`: the provider's table named by a digest, or
/// the device's own for null. Null where none is kept.
typedef GeoSiteReader = Future<Uint8List?> Function(String? digest);

GeoSiteReader geoSiteReaderOf(
  GeoTablesStore device,
  ProviderGeoTablesStore providers,
) =>
    (digest) => digest == null
    ? device.readGeoSite()
    : providers.read((kind: RuleKind.geosite, digest: digest));

const RuleSets noSetsHeld = (lists: _noList, categories: _noCategory);

RuleListIndex? _noList(String digest) => null;

bool _noCategory(String code, String? table, String name) => false;

/// What the lists and categories of [policies] hold of the names with a
/// resolver of their own. A file that does not read holds nothing.
Future<RuleSets> resolverSetsOf(
  Iterable<TrafficPolicy> policies, {
  required RuleListReader lists,
  required GeoSiteReader categories,
}) async {
  final (:names, :rules) = _resolverQuestion(policies);
  if (names.isEmpty || rules.isEmpty) return noSetsHeld;
  final (heldLists, heldCategories) = await (
    _listsHolding(names, rules, lists),
    _categoriesHolding(names, rules, categories),
  ).wait;
  return (
    lists: (String digest) => heldLists[digest],
    categories: (String code, String? table, String name) =>
        heldCategories[(code, table)]?.contains(name) ?? false,
  );
}

/// Whether [resolverSetsOf] has a file to read.
bool asksResolverSets(Iterable<TrafficPolicy> policies) {
  final (:names, :rules) = _resolverQuestion(policies);
  return names.isNotEmpty && rules.isNotEmpty;
}

({Set<String> names, List<TrafficRule> rules}) _resolverQuestion(
  Iterable<TrafficPolicy> policies,
) => (
  names: {
    for (final policy in policies)
      for (final rule in policy.activeResolverRules) rule.value.toLowerCase(),
  },
  rules: [
    for (final policy in policies)
      for (final rule in policy.rulesInForce)
        if (rule.kind == RuleKind.list || rule.kind == RuleKind.geosite) rule,
  ],
);

Future<Map<String, RuleListIndex>> _listsHolding(
  Set<String> names,
  List<TrafficRule> rules,
  RuleListReader read,
) async {
  try {
    final files = await readRuleListFiles(rules, read);
    if (files.isEmpty) return const {};
    return await overRuleLists(files, (lists) {
      return <String, RuleListIndex>{
        for (final digest in files.keys) digest: ?_cutTo(names, lists(digest)),
      };
    });
  } on Object catch (error, stackTrace) {
    _logger.warning('The lists were not asked about', error, stackTrace);
    return const {};
  }
}

RuleListIndex? _cutTo(Set<String> names, RuleListIndex? index) {
  if (index == null) return null;
  final entries = [for (final name in names) ?index.entryOf(name)];
  return RuleListIndex(
    names: {
      for (final entry in entries)
        if (!entry.zone) entry.value,
    },
    zones: {
      for (final entry in entries)
        if (entry.zone) entry.value,
    },
  );
}

typedef _Category = (String code, String? table);

Future<Map<_Category, Set<String>>> _categoriesHolding(
  Set<String> names,
  List<TrafficRule> rules,
  GeoSiteReader read,
) async {
  final codes = <String?, Set<String>>{};
  for (final rule in rules) {
    if (rule.kind == RuleKind.geosite) {
      (codes[rule.table] ??= {}).add(rule.value);
    }
  }
  final held = <_Category, Set<String>>{};
  for (final MapEntry(key: table, value: asked) in codes.entries) {
    try {
      final bytes = await read(table);
      if (bytes == null) continue;
      final found = await _heldIn(bytes, asked, names);
      for (final MapEntry(key: code, value: names) in found.entries) {
        held[(code, table)] = names;
      }
    } on Object catch (error, stackTrace) {
      _logger.warning('A category was not asked about', error, stackTrace);
    }
  }
  return held;
}

/// Outside its caller, so the isolate is sent the arguments alone.
Future<Map<String, Set<String>>> _heldIn(
  Uint8List table,
  Set<String> codes,
  Set<String> names,
) => Isolate.run(
  () => {for (final code in codes) code: geoSiteNamesHeld(table, code, names)},
);
