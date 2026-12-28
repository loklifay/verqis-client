import 'dart:convert';
import 'dart:typed_data';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../config/json_read.dart';
import 'rule_list_index.dart';

/// The original's site list: a JSON array of
/// `{"hostname": ..., "ips": [...], "ip": ...}`. `ip` repeats the first address
/// for older builds. The addresses are read past, a name is matched as a name.
abstract final class _SiteListKeys {
  static const String hostname = 'hostname';
  static const String addresses = 'ips';
  static const String legacyAddress = 'ip';
}

typedef SiteListImport = ({List<TrafficRule> rules, int skipped});

typedef SiteListExport = ({
  String json,
  int written,
  int disabled,
  int skipped,
});

/// A warning, not a limit: a country is usually one `geoip` rule instead.
const int siteListWarnAbove = 2000;

/// The original's JSON, AdBlock, or plain lines (with `hosts` lines), told
/// apart by the text, after unpacking base64. Runs where it is called: all
/// 30 000 lines of `antifilter` parse in 41 ms, less than an isolate costs.
Future<Result<SiteListImport>> readSiteList(
  String text, {
  required RuleDirection direction,
}) async {
  final unpacked = _decodeBase64List(text) ?? text;
  // An AdBlock header such as `[AutoProxy 0.2.9]` also opens with a bracket.
  if (_looksLikeAdblock(unpacked)) {
    return _decodeAdblockList(unpacked, direction: direction);
  }
  return unpacked.trimLeft().startsWith('[')
      ? decodeSiteList(unpacked, direction: direction)
      : decodeSiteLines(unpacked, direction: direction);
}

/// `10.0.0.0/8` and `1.1.1.1` are addresses, the rest zones, `*.ru` and `.ru`
/// among them, a `hosts` line names only its names. An unreadable line is
/// counted as skipped, not fatal.
Result<SiteListImport> decodeSiteLines(
  String text, {
  required RuleDirection direction,
}) {
  final rules = <TrafficRule, TrafficRule>{};
  var skipped = 0;

  for (final line in LineSplitter.split(text)) {
    final entry = _withoutComment(line);
    if (entry.isEmpty) continue;

    final read = _entryRules(entry, direction);
    if (read.isEmpty) {
      skipped++;
      continue;
    }
    for (final rule in read) {
      rules[rule] = rule;
    }
  }

  return Success((rules: rules.values.toList(), skipped: skipped));
}

/// `//` opens a comment only where it starts a word, or `https://` would.
String _withoutComment(String line) =>
    line.split('#').first.split(RegExp(r'(^|\s)//')).first.trim();

/// A URL in a plain list names its host.
String _hostOfUrl(String entry) {
  if (!entry.contains('://')) return entry;
  final host = Uri.tryParse(entry)?.host ?? '';
  return host.isEmpty ? entry : host;
}

/// A `hosts` line (`0.0.0.0 a.example b.example`) is recognised by its first
/// field parsing as an address, which is a sink, not a rule.
List<TrafficRule> _entryRules(String entry, RuleDirection direction) {
  final fields = entry.split(_spaces);
  if (fields.length > 1 && normalizeCidr(fields.first) != null) {
    final named = <TrafficRule>[];
    for (final host in fields.skip(1)) {
      final rule = siteRule(host: host, direction: direction, exact: true);
      if (rule != null) named.add(rule);
    }
    return named;
  }

  final rule = _lineRule(_hostOfUrl(entry), direction);
  return rule == null ? const [] : [rule];
}

final RegExp _spaces = RegExp(r'\s+');

TrafficRule? _lineRule(String entry, RuleDirection direction) {
  if (entry.startsWith('*.') || entry.startsWith('.')) {
    return parseRule(
      kind: RuleKind.zone,
      value: entry.replaceFirst(RegExp(r'^\*?\.'), ''),
      direction: direction,
    );
  }
  return siteRule(host: entry, direction: direction);
}

/// The file carries no direction, so the caller gives one.
Result<SiteListImport> decodeSiteList(
  String text, {
  required RuleDirection direction,
}) {
  final Object? document;
  try {
    document = jsonDecode(text);
  } on FormatException {
    return const Failure(ConfigFailure(ConfigFailureReason.malformed));
  }
  if (document is! List) {
    return const Failure(ConfigFailure(ConfigFailureReason.malformed));
  }

  // As in the original: the last duplicate wins, at the first one's position.
  final rules = <TrafficRule, TrafficRule>{};
  var skipped = 0;
  for (final entry in document) {
    final rule = entry is Map<String, Object?>
        ? _ruleOf(entry, direction)
        : null;
    if (rule == null) {
      skipped++;
      continue;
    }
    rules[rule] = rule;
  }

  return Success((rules: rules.values.toList(), skipped: skipped));
}

/// Only addresses and names fit. Switched-off rules are written and counted,
/// since the format cannot say «off» and they return enabled. [resolved] fills
/// a name's `ips`, which the original routes by and never looks up itself.
SiteListExport encodeSiteList(
  Iterable<TrafficRule> rules, {
  Map<String, List<String>> resolved = const {},
}) {
  final entries = <Map<String, Object?>>[];
  var disabled = 0;
  var skipped = 0;

  for (final rule in rules) {
    if (!writtenForOriginal(rule)) {
      skipped++;
      continue;
    }
    if (!rule.enabled) disabled++;
    final name = siteNameForOriginal(rule);
    final addresses = rule.kind == RuleKind.ip
        ? [name]
        : resolved[rule.value] ?? const <String>[];
    entries.add(<String, Object?>{
      _SiteListKeys.hostname: name,
      _SiteListKeys.addresses: addresses,
      _SiteListKeys.legacyAddress: addresses.isEmpty ? '' : addresses.first,
    });
  }

  return (
    json: const JsonEncoder.withIndent('    ').convert(entries),
    written: entries.length,
    disabled: disabled,
    skipped: skipped,
  );
}

/// [encodeSiteList] with each list of [files] in place of its names and zones,
/// off the UI isolate where there is one.
Future<SiteListExport> encodeExpandedSiteList(
  List<TrafficRule> rules, {
  required Map<String, Uint8List> files,
  Map<String, List<String>> resolved = const {},
}) async => files.isEmpty
    ? encodeSiteList(rules, resolved: resolved)
    : overExpandedRules(
        rules,
        files,
        (expanded) => encodeSiteList(expanded, resolved: resolved),
      );

TrafficRule? _ruleOf(Map<String, Object?> entry, RuleDirection direction) {
  final host = readString(entry, _SiteListKeys.hostname);
  if (host == null) return null;
  return siteRule(host: host, direction: direction);
}

/// The original has no zones and resolves every name it lists, so a zone goes
/// as its own name, and a name without a dot is not a site there. A rule held
/// to some flows would hold for all of them there.
bool writtenForOriginal(TrafficRule rule) =>
    rule.flow == null &&
    switch (rule.kind) {
      RuleKind.ip => true,
      RuleKind.domain || RuleKind.zone => rule.value.contains('.'),
      RuleKind.regex ||
      RuleKind.geoip ||
      RuleKind.geosite ||
      RuleKind.list => false,
    };

/// The names whose addresses the original's `ips` needs.
Set<String> namesForOriginal(Iterable<TrafficRule> rules) => {
  for (final rule in rules)
    if (rule.kind != RuleKind.ip && writtenForOriginal(rule)) rule.value,
};

/// The original writes a single address without `/32`.
String siteNameForOriginal(TrafficRule rule) {
  if (rule.kind != RuleKind.ip) return rule.value;
  final slash = rule.value.lastIndexOf('/');
  if (slash < 0) return rule.value;

  final address = rule.value.substring(0, slash);
  final full = address.contains(':') ? '128' : '32';
  return rule.value.substring(slash + 1) == full ? address : rule.value;
}

/// The header is often missing, `||` and `@@` mean nothing in a plain list.
bool _looksLikeAdblock(String text) {
  for (final line in LineSplitter.split(text)) {
    final entry = line.trim();
    if (entry.isEmpty) continue;
    if (entry.startsWith('[AutoProxy') || entry.startsWith('[Adblock')) {
      return true;
    }
    if (entry.startsWith('||') || entry.startsWith('@@')) return true;
  }
  return false;
}

/// Paths are dropped, since no consumer of a rule sees one, which errs toward
/// matching more. `@@` points the other way from the list.
Result<SiteListImport> _decodeAdblockList(
  String text, {
  required RuleDirection direction,
}) {
  final rules = <TrafficRule, TrafficRule>{};
  var skipped = 0;

  for (final line in LineSplitter.split(text)) {
    var entry = line.trim();
    if (entry.isEmpty || entry.startsWith('!') || entry.startsWith('[')) {
      continue;
    }

    var pointing = direction;
    if (entry.startsWith('@@')) {
      entry = entry.substring(2);
      pointing = _otherWay(direction);
    }

    final rule = _adblockRule(entry, pointing);
    if (rule == null) {
      skipped++;
      continue;
    }
    rules[rule] = rule;
  }

  return Success((rules: rules.values.toList(), skipped: skipped));
}

RuleDirection _otherWay(RuleDirection direction) =>
    direction == RuleDirection.tunnel
    ? RuleDirection.bypass
    : RuleDirection.tunnel;

TrafficRule? _adblockRule(String entry, RuleDirection direction) {
  if (entry.length > 2 && entry.startsWith('/') && entry.endsWith('/')) {
    return parseRule(
      kind: RuleKind.regex,
      value: entry.substring(1, entry.length - 1),
      direction: direction,
    );
  }

  if (entry.startsWith('||')) {
    return _adblockZone(entry.substring(2), direction);
  }
  if (entry.startsWith('.')) {
    return _adblockZone(entry.substring(1), direction);
  }

  final host = _hostPart(entry.startsWith('|') ? entry.substring(1) : entry);
  if (!_isPlainHost(host)) return null;
  return siteRule(host: host, direction: direction, exact: true);
}

TrafficRule? _adblockZone(String value, RuleDirection direction) {
  final host = _hostPart(value);
  if (!_isPlainHost(host)) return null;
  return parseRule(kind: RuleKind.zone, value: host, direction: direction);
}

/// A `*` other than a leading `*.` has no rule kind, and `toAsciiDomain` would
/// let it through.
bool _isPlainHost(String host) =>
    host.isNotEmpty && !host.replaceFirst(_leadingStar, '').contains('*');

final RegExp _leadingStar = RegExp(r'^\*\.');

String _hostPart(String value) {
  var text = value.replaceFirst(_adblockScheme, '');
  for (final separator in const ['^', '/', '?', '#', ':']) {
    final index = text.indexOf(separator);
    if (index >= 0) text = text.substring(0, index);
  }
  return text.trim();
}

final RegExp _adblockScheme = RegExp(
  r'^[a-z][a-z0-9+.-]*://',
  caseSensitive: false,
);

/// Null when [text] is not base64, `gfwlist.txt` carries no other sign of it.
String? _decodeBase64List(String text) {
  if (text.contains(_outsideBase64)) return null;
  final packed = text.replaceAll(_whitespace, '');
  if (packed.length < 64 || !_base64.hasMatch(packed)) return null;
  try {
    final unpacked = utf8.decode(base64.decode(packed));
    return unpacked.contains('\n') && unpacked.contains('.') ? unpacked : null;
  } on FormatException {
    return null;
  }
}

final RegExp _whitespace = RegExp(r'\s');
final RegExp _outsideBase64 = RegExp(r'[^A-Za-z0-9+/=\s]');
final RegExp _base64 = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');
