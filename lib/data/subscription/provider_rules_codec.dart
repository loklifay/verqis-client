import 'dart:convert';
import 'dart:isolate';

import '../../core/digest.dart';
import '../../core/https_url.dart';
import '../../core/text/base64_text.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../config/json_read.dart';

typedef ProviderRulesRead = ({
  ProviderRuleSet? set,
  ProviderRulesRefusal? refusal,
});

ProviderRulesRead _refused(
  ProviderRulesRefusalReason reason, {
  String? value,
}) => (set: null, refusal: ProviderRulesRefusal(reason, value: value));

const int _formatVersion = 1;

/// [parseProviderRuleSet] on an isolate of its own past [_parsedApartFrom]
/// characters, as a subscription's servers are.
Future<ProviderRulesRead> parseProviderRuleSetApart(String body) =>
    _apart(body, parseProviderRuleSet);

/// [parseHappRouting] the same way: a profile rides in the link as base64.
Future<ProviderRulesRead> parseHappRoutingApart(String link) =>
    _apart(link, parseHappRouting);

Future<ProviderRulesRead> _apart(
  String text,
  ProviderRulesRead Function(String text) parse,
) async => text.length < _parsedApartFrom
    ? parse(text)
    : Isolate.run(() => parse(text));

const int _parsedApartFrom = 8 * 1024;

/// `{"version": 1, "rules": [{"kind", "value", "direction"}],
/// "geo": [{"set", "url", "sha256"}]}`. Any rule or table it cannot take
/// refuses the whole set, so no rule changes direction.
ProviderRulesRead parseProviderRuleSet(String body) {
  final document = decodeJsonObject(body);
  return document == null
      ? _refused(ProviderRulesRefusalReason.unreadable)
      : _readRuleSet(document);
}

ProviderRulesRead _readRuleSet(Map<String, Object?> document) {
  if (const [
    'inbounds',
    'outbounds',
    'routing',
    'route',
  ].any(document.containsKey)) {
    return _refused(ProviderRulesRefusalReason.foreignFormat);
  }
  if (document['version'] != _formatVersion) {
    return _refused(ProviderRulesRefusalReason.unsupportedVersion);
  }

  final rules = <TrafficRule>[];
  for (final entry in readObjectList(document, 'rules')) {
    final kind = enumNamed(RuleKind.values, readString(entry, 'kind'));
    final direction = enumNamed(
      RuleDirection.values,
      readString(entry, 'direction'),
    );
    final value = readString(entry, 'value') ?? '';
    if (direction == RuleDirection.bypassDpi) {
      return _refused(ProviderRulesRefusalReason.dpiDirection, value: value);
    }
    final rule = kind == null || direction == null
        ? null
        : parseRule(kind: kind, value: value, direction: direction);
    if (rule == null) {
      return _refused(ProviderRulesRefusalReason.badRule, value: value);
    }
    rules.add(rule);
  }

  final tables = <ProviderGeoTable>[];
  final declared = document['geo'];
  if (declared != null) {
    if (declared is! List<Object?>) {
      return _refused(ProviderRulesRefusalReason.badTable);
    }
    for (final entry in declared) {
      final fields = entry is Map<String, Object?> ? entry : null;
      final table = fields == null ? null : _tableOf(fields);
      if (table == null || tables.any((held) => held.kind == table.kind)) {
        return _refused(
          ProviderRulesRefusalReason.badTable,
          value: fields == null ? null : readString(fields, 'set'),
        );
      }
      tables.add(table);
    }
  }
  return (
    set: ProviderRuleSet(rules: _distinct(rules), tables: tables),
    refusal: null,
  );
}

final RegExp _sha256 = RegExp(r'^[0-9a-f]{64}$');

ProviderGeoTable? _tableOf(Map<String, Object?> fields) {
  final kind = switch (readString(fields, 'set')) {
    'geoip' => RuleKind.geoip,
    'geosite' => RuleKind.geosite,
    _ => null,
  };
  final url = httpsUrl(readString(fields, 'url') ?? '');
  final sha256 = readString(fields, 'sha256')?.trim().toLowerCase() ?? '';
  if (kind == null || url == null || !_sha256.hasMatch(sha256)) return null;
  return ProviderGeoTable(kind: kind, url: url, sha256: sha256);
}

/// The withdrawal of a profile, which is a version too: an empty one.
const String happRoutingOff = 'happ://routing/off';

/// A Happ routing link: `happ://routing/add/{base64}`, `.../onadd/{base64}` or
/// [happRoutingOff]. Only the lists of sites and addresses are taken, the
/// rest is named as not applied.
ProviderRulesRead parseHappRouting(String link) {
  final text = link.trim();
  if (text == happRoutingOff) {
    return (set: const ProviderRuleSet(rules: []), refusal: null);
  }
  final match = RegExp(
    r'^happ://routing/(?:on)?add/(.+)$',
    caseSensitive: false,
  ).firstMatch(text);
  final decoded = match == null ? null : base64Text(match.group(1) ?? '');
  final Object? profile;
  try {
    profile = decoded == null ? null : jsonDecode(decoded);
  } on FormatException {
    return _refused(ProviderRulesRefusalReason.unreadable);
  }
  if (profile is! Map<String, Object?>) {
    return _refused(ProviderRulesRefusalReason.unreadable);
  }

  final rules = <TrafficRule>[];
  for (final (key, direction) in const [
    ('ProxySites', RuleDirection.tunnel),
    ('ProxyIp', RuleDirection.tunnel),
    ('DirectSites', RuleDirection.bypass),
    ('DirectIp', RuleDirection.bypass),
    ('BlockSites', RuleDirection.block),
    ('BlockIp', RuleDirection.block),
  ]) {
    final addresses = key.endsWith('Ip');
    for (final entry in _strings(profile[key])) {
      final rule = addresses
          ? _happAddress(entry, direction)
          : _happSite(entry, direction);
      if (rule == null) {
        return _refused(ProviderRulesRefusalReason.badRule, value: entry);
      }
      rules.add(rule);
    }
  }

  final fields = profile;
  bool given(String key) => _given(fields[key]);
  return (
    set: ProviderRuleSet(
      rules: _distinct(rules),
      ignored: {
        if (given('Geoipurl') || given('Geositeurl'))
          ProviderRulesIgnored.geoTables,
        if (const [
          'RemoteDNSType',
          'RemoteDNSDomain',
          'RemoteDNSIP',
          'DomesticDNSType',
          'DomesticDNSDomain',
          'DomesticDNSIP',
          'DnsHosts',
        ].any(given))
          ProviderRulesIgnored.dns,
        if (const ['DomainStrategy', 'FakeDNS', 'GlobalProxy'].any(given))
          ProviderRulesIgnored.engineSettings,
      },
    ),
    refusal: null,
  );
}

/// XRay's domain syntax: a bare string or `keyword:` is a substring, which a
/// pattern says exactly. `ext:` names a file this device does not have.
TrafficRule? _happSite(String entry, RuleDirection direction) {
  final (kind, value) = switch (_prefixed(entry)) {
    ('domain', final value) => (RuleKind.zone, value),
    ('full', final value) => (RuleKind.domain, value),
    ('regexp', final value) => (RuleKind.regex, value),
    ('geosite', final value) => (RuleKind.geosite, value),
    ('keyword', final value) ||
    (null, final value) => (RuleKind.regex, _literalPattern(value)),
    _ => (null, ''),
  };
  if (kind == null) return null;
  return parseRule(kind: kind, value: value, direction: direction);
}

TrafficRule? _happAddress(String entry, RuleDirection direction) =>
    switch (_prefixed(entry)) {
      ('geoip', final value) when !value.startsWith('!') => parseRule(
        kind: RuleKind.geoip,
        value: value,
        direction: direction,
      ),
      (null, final value) => parseRule(
        kind: RuleKind.ip,
        value: value,
        direction: direction,
      ),
      _ => null,
    };

/// A scheme-free `prefix:rest`. An IPv6 address has colons but no prefix.
(String?, String) _prefixed(String entry) {
  final colon = entry.indexOf(':');
  if (colon <= 0) return (null, entry);
  final prefix = entry.substring(0, colon).toLowerCase();
  if (!RegExp(r'^[a-z]+$').hasMatch(prefix)) return (null, entry);
  return (prefix, entry.substring(colon + 1));
}

/// Escapes only what both regex dialects escape the same way.
String _literalPattern(String text) =>
    text.replaceAllMapped(RegExp(r'[.\-+*?()\[\]{}|^$\\/]'), (match) {
      return '\\${match.group(0)}';
    });

bool _given(Object? value) => switch (value) {
  null => false,
  final String text => text.trim().isNotEmpty,
  final List<Object?> list => list.isNotEmpty,
  final Map<Object?, Object?> map => map.isNotEmpty,
  _ => true,
};

List<String> _strings(Object? value) => switch (value) {
  final List<Object?> list => [
    for (final item in list)
      if (item is String && item.trim().isNotEmpty) item.trim(),
  ],
  _ => const [],
};

List<TrafficRule> _distinct(List<TrafficRule> rules) {
  final seen = <TrafficRule>{};
  return [
    for (final rule in rules)
      if (seen.add(rule)) rule,
  ];
}

abstract final class _StoredKeys {
  static const String rules = 'rules';
  static const String ignored = 'ignored';
  static const String tables = 'tables';
  static const String absent = 'absent';
  static const String digest = 'digest';
  static const String accepted = 'accepted';
  static const String enabled = 'enabled';
  static const String received = 'received';
  static const String declined = 'declined';
  static const String refusal = 'refusal';
  static const String reason = 'reason';
  static const String value = 'value';
  static const String version = 'version';
  static const String at = 'at';
}

/// The document [parseProviderRuleSet] reads back as [rules], without tables.
String providerRuleSetDocument(List<TrafficRule> rules) => jsonEncode({
  'version': _formatVersion,
  'rules': [
    for (final rule in rules)
      {
        'kind': rule.kind.name,
        'value': rule.value,
        'direction': rule.direction.name,
      },
  ],
});

Map<String, Object?> encodeProviderRuleSet(ProviderRuleSet set) => {
  _StoredKeys.rules: [
    for (final rule in set.rules)
      {
        'kind': rule.kind.name,
        'value': rule.value,
        'direction': rule.direction.name,
      },
  ],
  if (set.ignored.isNotEmpty)
    _StoredKeys.ignored: [for (final item in set.ignored) item.name],
  if (set.tables.isNotEmpty)
    _StoredKeys.tables: [for (final table in set.tables) _encodeTable(table)],
  if (set.absent.isNotEmpty)
    _StoredKeys.absent: [
      for (final rule in set.absent)
        {'kind': rule.kind.name, 'value': rule.value},
    ],
};

/// Tells one published version from another across restarts. A set holds
/// thousands of rules, so it is read off the UI isolate.
Future<String> providerRuleSetVersion(ProviderRuleSet set) => Isolate.run(
  () => sha256Hex(utf8.encode(jsonEncode(encodeProviderRuleSet(set)))),
);

Map<String, Object?> _encodeTable(ProviderGeoTable table) => {
  'set': table.kind.name,
  'url': table.url.toString(),
  'sha256': table.sha256,
  _StoredKeys.digest: ?table.digest,
};

/// Through [parseProviderRuleSet]'s own checks, so a stored document cannot
/// carry what an arriving one could not. A stored set always holds its tables,
/// so one that lost a digest is dropped.
ProviderRuleSet? _decodeProviderRuleSet(Map<String, Object?> json) {
  if (!json.containsKey(_StoredKeys.rules)) return null;
  final stored = readObjectList(json, _StoredKeys.tables);
  final set = _readRuleSet({
    'version': _formatVersion,
    _StoredKeys.rules: json[_StoredKeys.rules],
    if (stored.isNotEmpty) 'geo': stored,
  }).set;
  if (set == null) return null;
  final held = <ProviderGeoTable>[];
  for (final (index, table) in set.tables.indexed) {
    final digest = readString(stored[index], _StoredKeys.digest) ?? '';
    if (!_sha256.hasMatch(digest)) return null;
    held.add(table.held(digest));
  }
  final absent = {
    for (final entry in readObjectList(json, _StoredKeys.absent))
      if (enumNamed(RuleKind.values, readString(entry, 'kind'))
          case final RuleKind kind)
        ?parseRule(
          kind: kind,
          value: readString(entry, 'value') ?? '',
          direction: RuleDirection.tunnel,
        ),
  };
  return ProviderRuleSet(
    rules: set.rules,
    ignored: {
      for (final name in readStringList(json, _StoredKeys.ignored))
        ?enumNamed(ProviderRulesIgnored.values, name),
    },
  ).over(held, absent: absent);
}

/// The part that goes into a backup: what was accepted and its switch.
Map<String, Object?> encodeAcceptedProviderRules(ProviderRulesState state) => {
  if (state.accepted case final ProviderRuleSet accepted)
    _StoredKeys.accepted: encodeProviderRuleSet(accepted),
  _StoredKeys.enabled: state.enabled,
};

/// The part that stays on the device: a version waiting or turned down.
Map<String, Object?> encodeReceivedProviderRules(ProviderRulesState state) => {
  if (state.received case final ProviderRuleSet received)
    _StoredKeys.received: encodeProviderRuleSet(received),
  if (state.declined) _StoredKeys.declined: true,
  if (state.refusal case final ProviderRulesRefusal refusal)
    _StoredKeys.refusal: {
      _StoredKeys.reason: refusal.reason.name,
      _StoredKeys.value: ?refusal.value,
      if (state.refused case (:final version, :final at)) ...{
        _StoredKeys.version: version,
        _StoredKeys.at: at.toIso8601String(),
      },
    },
};

ProviderRulesState decodeProviderRulesState({
  Map<String, Object?> accepted = const {},
  Map<String, Object?> received = const {},
}) => ProviderRulesState(
  accepted: _decodeProviderRuleSet(readObject(accepted, _StoredKeys.accepted)),
  enabled: accepted[_StoredKeys.enabled] != false,
  received: _decodeProviderRuleSet(readObject(received, _StoredKeys.received)),
  declined: received[_StoredKeys.declined] == true,
  refusal: _decodeRefusal(readObject(received, _StoredKeys.refusal)),
  refused: _decodeRefused(readObject(received, _StoredKeys.refusal)),
);

RefusedRuleSet? _decodeRefused(Map<String, Object?> json) {
  final version = readString(json, _StoredKeys.version);
  final at = DateTime.tryParse(readString(json, _StoredKeys.at) ?? '');
  return version == null || at == null ? null : (version: version, at: at);
}

ProviderRulesRefusal? _decodeRefusal(Map<String, Object?> json) {
  final reason = enumNamed(
    ProviderRulesRefusalReason.values,
    readString(json, _StoredKeys.reason),
  );
  if (reason == null) return null;
  return ProviderRulesRefusal(
    reason,
    value: readString(json, _StoredKeys.value),
  );
}
