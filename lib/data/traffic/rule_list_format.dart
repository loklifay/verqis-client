import 'dart:convert';
import 'dart:typed_data';

import '../../core/digest.dart';
import '../../domain/traffic/rule_list.dart';
import '../geo/geo_table_format.dart';

/// The first line of a list file. The engines refuse a file without it.
const String ruleListHeader = '#verqis-rule-list 1';

const String _zoneMark = '.';
const String _nameMark = '=';

/// The geosite category of a list's names, as rules spell codes.
const String ruleListNamesCode = 'names';

/// The geosite category of a list's zones of [depth] labels.
String ruleListZonesCode(int depth) => 'zones-$depth';

/// A list file with what is written from it, values made canonical once.
typedef RuleListWrite = ({
  Uint8List file,
  Uint8List table,
  String tableDigest,
  RuleListFile description,
});

/// The canonical file, its geosite table for the XRay core and their digests.
/// Values are expected in punycode.
RuleListWrite writeRuleList({
  required Iterable<String> names,
  required Iterable<String> zones,
}) {
  final nameSet = {for (final name in names) _canonical(name)};
  final zoneSet = {for (final zone in zones) _canonical(zone)};
  final file = _encode(nameSet, zoneSet);
  final table = _table(nameSet, zoneSet);
  final depths = <int, int>{};
  for (final zone in zoneSet) {
    depths.update(_labelsOf(zone), (count) => count + 1, ifAbsent: () => 1);
  }
  return (
    file: file,
    table: table,
    tableDigest: sha256Hex(table),
    description: RuleListFile(
      digest: sha256Hex(file),
      names: nameSet.length,
      zones: depths,
    ),
  );
}

/// The bytes the Go `rulelist.Encode` writes for the same values, so one list
/// always has one digest.
Uint8List _encode(Set<String> names, Set<String> zones) {
  // Values are ASCII, so code units sort as the bytes do.
  final lines = [
    for (final zone in zones) '$_zoneMark$zone',
    for (final name in names) '$_nameMark$name',
  ]..sort();
  final text = StringBuffer('$ruleListHeader\n');
  for (final line in lines) {
    text
      ..write(line)
      ..write('\n');
  }
  return ascii.encode(text.toString());
}

Uint8List _table(Set<String> names, Set<String> zones) {
  final byDepth = <int, List<String>>{};
  for (final zone in zones.toList()..sort()) {
    (byDepth[_labelsOf(zone)] ??= []).add(zone);
  }
  return encodeGeoSiteTable({
    if (names.isNotEmpty)
      ruleListNamesCode.toUpperCase(): [
        for (final name in names.toList()..sort()) (GeoSiteMatch.name, name),
      ],
    for (final depth in byDepth.keys.toList()..sort())
      ruleListZonesCode(depth).toUpperCase(): [
        for (final zone in byDepth[depth] ?? const <String>[])
          (GeoSiteMatch.zone, zone),
      ],
  });
}

/// Null for bytes that are not a list file: a header, then `.zone` and `=name`
/// lines in ascending order, every one ending in LF.
RuleListIndex? parseRuleList(Uint8List bytes) {
  final String text;
  try {
    text = ascii.decode(bytes);
  } on FormatException {
    return null;
  }
  if (!text.startsWith('$ruleListHeader\n')) return null;
  final names = <String>{};
  final zones = <String>{};
  String? previous;
  var at = ruleListHeader.length + 1;
  while (at < text.length) {
    final end = text.indexOf('\n', at);
    if (end < 0) return null;
    final line = text.substring(at, end);
    if (line.length < 2) return null;
    if (previous != null && line.compareTo(previous) <= 0) return null;
    switch (line[0]) {
      case _zoneMark:
        zones.add(line.substring(1));
      case _nameMark:
        names.add(line.substring(1));
      default:
        return null;
    }
    previous = line;
    at = end + 1;
  }
  return RuleListIndex(names: names, zones: zones);
}

String _canonical(String value) {
  final trimmed = value.trim().toLowerCase();
  return trimmed.endsWith('.')
      ? trimmed.substring(0, trimmed.length - 1)
      : trimmed;
}

int _labelsOf(String name) => '.'.allMatches(name).length + 1;
