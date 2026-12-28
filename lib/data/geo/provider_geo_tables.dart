import 'dart:isolate';
import 'dart:typed_data';

import '../../core/digest.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../net/https_fetch.dart';
import '../subscription/provider_rules_codec.dart';
import 'geo_sets.dart';
import 'geo_table_format.dart';
import 'provider_geo_store.dart';

const AppLogger _logger = AppLogger('geo');

/// A seam, so tests need no network.
typedef ProviderTableFetch = Future<HttpsBytes> Function(
  Uri url,
  RuleKind kind,
);

/// As large as the device's own download allows.
int providerTableCeiling(RuleKind kind) =>
    kind == RuleKind.geosite ? 8 * 1024 * 1024 : 64 * 1024 * 1024;

/// The cut a set keeps of one table, and the codes it named that the table
/// does not carry.
typedef _Cut = ({Uint8List table, String digest, Set<String> missing});

/// Null when [whole] is not the file [sha256] names or not a table of [kind].
_Cut? _cutProviderTable(
  Uint8List whole, {
  required RuleKind kind,
  required String sha256,
  required Set<String> codes,
}) {
  if (sha256Hex(whole) != sha256) return null;
  try {
    final carried = {
      for (final code
          in (kind == RuleKind.geosite
                  ? geoSiteCodes(whole)
                  : geoIpCodes(whole))
              .keys)
        normalizeGeoCode(code),
    };
    final missing = {
      for (final code in codes)
        if (!carried.contains(normalizeGeoCode(code))) code,
    };
    final table = trimGeoTable(whole, codes.difference(missing));
    return (table: table, digest: sha256Hex(table), missing: missing);
  } on GeoTableFormatException {
    return null;
  }
}

/// Every table arrives, is checked against its published digest and cut to
/// the set's codes before the version exists at all. One that fails refuses
/// the set whole.
Future<ProviderRulesRead> prepareProviderRuleSet(
  ProviderRuleSet set, {
  required ProviderTableFetch fetch,
  required ProviderGeoTablesStore store,
  int? ceiling,
}) async {
  if (set.tables.isEmpty) return (set: set, refusal: null);
  final held = <ProviderGeoTable>[];
  final absent = <TrafficRule>{};
  for (final table in set.tables) {
    final codes = _codesOf(set, table.kind);
    final (:cut, :refusal) = await _arrive(
      table,
      codes,
      fetch: fetch,
      store: store,
      ceiling: ceiling,
    );
    if (cut == null) return (set: null, refusal: refusal);
    held.add(table.held(cut.digest));
    absent.addAll([
      for (final rule in set.rules)
        if (rule.kind == table.kind && cut.missing.contains(rule.value)) rule,
    ]);
  }
  return (set: set.over(held, absent: absent), refusal: null);
}

/// A held table gone from this device, as after a restore from a backup:
/// fetched again, it must cut to the very digest the accepted set names.
Future<bool> restoreProviderTable(
  ProviderRuleSet set,
  ProviderGeoTable table, {
  required ProviderTableFetch fetch,
  required ProviderGeoTablesStore store,
}) async {
  final outcome = await _arrive(
    table,
    _codesOf(set, table.kind),
    fetch: fetch,
    store: store,
    expecting: table.digest,
  );
  return outcome.cut != null;
}

Set<String> _codesOf(ProviderRuleSet set, RuleKind kind) => {
  for (final rule in set.rules)
    if (rule.kind == kind) rule.value,
};

typedef _Arrival = ({_Cut? cut, ProviderRulesRefusal? refusal});

Future<_Arrival> _arrive(
  ProviderGeoTable table,
  Set<String> codes, {
  required ProviderTableFetch fetch,
  required ProviderGeoTablesStore store,
  String? expecting,
  int? ceiling,
}) async {
  _Arrival refused(ProviderRulesRefusalReason reason) => (
    cut: null,
    refusal: ProviderRulesRefusal(reason, value: table.kind.name),
  );

  final answer = await fetch(table.url, table.kind);
  final whole = answer.bytes;
  if (whole == null) {
    _logger.warning(
      'A provider ${table.kind.name} table did not arrive: '
      '${answer.failure?.name}',
    );
    return refused(ProviderRulesRefusalReason.tableUnreachable);
  }
  final sha256 = table.sha256;
  final cut = await Isolate.run(
    () => _cutProviderTable(
      whole,
      kind: table.kind,
      sha256: sha256,
      codes: codes,
    ),
  );
  if (cut == null || (expecting != null && cut.digest != expecting)) {
    _logger.warning('A provider ${table.kind.name} table is not the one named');
    return refused(ProviderRulesRefusalReason.tableMismatch);
  }
  if (ceiling != null && cut.table.length > ceiling) {
    _logger.warning(
      'A provider ${table.kind.name} table of ${cut.table.length} bytes '
      'is past the ceiling of $ceiling',
    );
    return refused(ProviderRulesRefusalReason.tableTooLarge);
  }
  // Not kept means not there: the next update asks again.
  if (!await store.write((kind: table.kind, digest: cut.digest), cut.table)) {
    return refused(ProviderRulesRefusalReason.tableUnreachable);
  }
  return (cut: cut, refusal: null);
}

/// What the stored sets name, which nothing may tidy away.
Set<ProviderGeoTableKey> providerTablesNamed(
  Iterable<ProviderRulesState> states,
) => {
  for (final state in states)
    for (final set in [?state.accepted, ?state.received])
      for (final table in set.tables)
        if (table.digest case final String digest)
          (kind: table.kind, digest: digest),
};

final RegExp _namedInConfig = RegExp(
  r'(geoip|geosite)-([0-9a-f]{64})\.dat'
  r'|"kind":"(geoip|geosite)"[^{}]*"table":"([0-9a-f]{64})"',
);

/// What a running session's config names, read off its text: the core holds
/// `ext:` names, the WireGuard family's rules a `table`.
Set<ProviderGeoTableKey> providerTablesInConfig(String config) => {
  for (final match in _namedInConfig.allMatches(config))
    (
      kind: (match.group(1) ?? match.group(3)) == RuleKind.geosite.name
          ? RuleKind.geosite
          : RuleKind.geoip,
      digest: match.group(2) ?? match.group(4) ?? '',
    ),
};
