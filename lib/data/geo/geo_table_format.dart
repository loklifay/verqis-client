import 'dart:io';
import 'dart:typed_data';

/// The starting choice of kept countries, as the full table is 23 MB. `private`
/// is the local-network set, not a country.
const List<String> defaultGeoipCountries = <String>[
  'private',
  'ru',
  'by',
  'ua',
  'kz',
  'cn',
  'ir',
  'tr',
];

final class GeoTableFormatException implements Exception {
  const GeoTableFormatException(this.message);

  final String message;

  @override
  String toString() => 'GeoTableFormatException: $message';
}

/// Copies kept records byte for byte, never re-encoding. Both tables are a
/// sequence of field-1 records carrying a field-1 code, so one cutter
/// serves both. `google@ads` matches the record of `google`.
Uint8List trimGeoTable(Uint8List table, Iterable<String> codes) {
  final wanted = <String>{
    for (final code in codes) _baseOf(code).toUpperCase(),
  };
  final kept = BytesBuilder(copy: false);
  final reader = _Reader(table, 0, table.length);

  while (!reader.done) {
    final start = reader.position;
    final entry = reader.message(field: 1, what: 'a table entry');
    final code = _codeOf(entry, what: 'a record');
    if (wanted.contains(code.toUpperCase())) {
      kept.add(Uint8List.sublistView(table, start, reader.position));
    }
  }
  return kept.takeBytes();
}

String _baseOf(String code) {
  final at = code.indexOf('@');
  return at < 0 ? code : code.substring(0, at);
}

/// Range counts by code, spelled as the table spells it.
Map<String, int> geoIpCodes(Uint8List table) {
  final codes = <String, int>{};
  final reader = _Reader(table, 0, table.length);

  while (!reader.done) {
    final entry = reader.message(field: 1, what: 'a GeoIPList entry');
    String? code;
    var ranges = 0;
    while (!entry.done) {
      final (field, wire) = entry.key();
      switch ((field, wire)) {
        case (1, _wireBytes):
          code = entry.string();
        case (2, _wireBytes):
          entry.skip(_wireBytes);
          ranges++;
        default:
          entry.skip(wire);
      }
    }
    if (code == null) {
      throw const GeoTableFormatException('a GeoIP record has no code');
    }
    codes[code] = (codes[code] ?? 0) + ranges;
  }
  return codes;
}

/// The codes among [codes] whose ranges hold each of [addresses], keyed by the
/// address as given, with codes in lower case as rules spell them. Scans the
/// whole table, so run it off the UI isolate.
Map<String, Set<String>> geoIpCountriesOf(
  Uint8List table,
  Set<String> codes,
  Iterable<String> addresses,
) {
  final targets = <String, Uint8List>{
    for (final address in addresses)
      if (InternetAddress.tryParse(address) case final InternetAddress parsed)
        address: parsed.rawAddress,
  };
  final found = <String, Set<String>>{
    for (final address in targets.keys) address: <String>{},
  };
  if (targets.isEmpty || codes.isEmpty) return found;
  final reader = _Reader(table, 0, table.length);

  while (!reader.done) {
    final entry = reader.message(field: 1, what: 'a GeoIPList entry');
    final code = _codeOf(entry, what: 'a GeoIP record').toLowerCase();
    if (!codes.contains(code)) continue;
    while (!entry.done) {
      final (field, wire) = entry.key();
      if ((field, wire) != (2, _wireBytes)) {
        entry.skip(wire);
        continue;
      }
      final (network, prefix) = _cidrOf(entry.nested());
      if (network == null) continue;
      for (final MapEntry(:key, :value) in targets.entries) {
        if (_within(value, network, prefix)) found[key]?.add(code);
      }
    }
  }
  return found;
}

/// The IPv4 ranges of each of [codes], which are in lower case as rules spell
/// them. Scans the whole table, so run it off the UI isolate.
Map<String, List<String>> geoIpRangesOf(Uint8List table, Set<String> codes) {
  final ranges = <String, List<String>>{};
  if (codes.isEmpty) return ranges;
  final reader = _Reader(table, 0, table.length);

  while (!reader.done) {
    final entry = reader.message(field: 1, what: 'a GeoIPList entry');
    final code = _codeOf(entry, what: 'a GeoIP record').toLowerCase();
    if (!codes.contains(code)) continue;
    final found = ranges[code] ??= [];
    while (!entry.done) {
      final (field, wire) = entry.key();
      if ((field, wire) != (2, _wireBytes)) {
        entry.skip(wire);
        continue;
      }
      if (_cidrOf(entry.nested())
          case (final Uint8List network, final int prefix)
          when network.length == 4 && prefix <= 32) {
        found.add('${network.join('.')}/$prefix');
      }
    }
  }
  return ranges;
}

/// The network is null where the record names none.
(Uint8List? network, int prefix) _cidrOf(_Reader cidr) {
  Uint8List? network;
  var prefix = 0;
  while (!cidr.done) {
    final (field, wire) = cidr.key();
    switch ((field, wire)) {
      case (1, _wireBytes):
        final bytes = cidr.nested();
        network = Uint8List.sublistView(
          bytes._bytes,
          bytes.position,
          bytes._end,
        );
      case (2, _wireVarint):
        prefix = cidr.varint();
      default:
        cidr.skip(wire);
    }
  }
  return (network, prefix);
}

bool _within(Uint8List address, Uint8List network, int prefix) {
  if (address.length != network.length || prefix > address.length * 8) {
    return false;
  }
  for (var index = 0; index * 8 < prefix; index++) {
    final bits = prefix - index * 8;
    final mask = bits >= 8 ? 0xFF : (0xFF << (8 - bits)) & 0xFF;
    if ((address[index] & mask) != (network[index] & mask)) return false;
  }
  return true;
}

/// Name counts by category and by `category@attribute`.
Map<String, int> geoSiteCodes(Uint8List table) {
  final codes = <String, int>{};
  final reader = _Reader(table, 0, table.length);

  while (!reader.done) {
    final entry = reader.message(field: 1, what: 'a GeoSiteList entry');
    final code = _codeOf(entry, what: 'a GeoSite record');
    var names = 0;
    final attributes = <String, int>{};
    while (!entry.done) {
      final (field, wire) = entry.key();
      if ((field, wire) != (2, _wireBytes)) {
        entry.skip(wire);
        continue;
      }
      names++;
      final domain = entry.nested();
      while (!domain.done) {
        final (domainField, domainWire) = domain.key();
        if ((domainField, domainWire) != (3, _wireBytes)) {
          domain.skip(domainWire);
          continue;
        }
        final attribute = domain.nested();
        while (!attribute.done) {
          final (attributeField, attributeWire) = attribute.key();
          if ((attributeField, attributeWire) == (1, _wireBytes)) {
            final key = '$code@${attribute.string()}';
            attributes[key] = (attributes[key] ?? 0) + 1;
          } else {
            attribute.skip(attributeWire);
          }
        }
      }
    }
    codes[code] = (codes[code] ?? 0) + names;
    for (final MapEntry(:key, :value) in attributes.entries) {
      codes[key] = (codes[key] ?? 0) + value;
    }
  }
  return codes;
}

/// The `Domain.Type` of xray-core's `routercommon`, in its numbering.
enum GeoSiteMatch {
  plain,
  regex,

  /// The name and everything under it.
  zone,

  /// Exactly the name.
  name,
}

/// One name of a category and how it is matched.
typedef GeoSiteEntry = ({GeoSiteMatch match, String value});

/// The entries of [code] in the order of the table, only those carrying every
/// attribute of `category@attribute@another`. Scans the whole table, so run it
/// off the UI isolate.
List<GeoSiteEntry> geoSiteEntriesOf(Uint8List table, String code) {
  final [base, ...attributes] = code.toLowerCase().split('@');
  final entries = <GeoSiteEntry>[];
  final reader = _Reader(table, 0, table.length);

  while (!reader.done) {
    final entry = reader.message(field: 1, what: 'a GeoSiteList entry');
    if (_codeOf(entry, what: 'a GeoSite record').toLowerCase() != base) {
      continue;
    }
    while (!entry.done) {
      final (field, wire) = entry.key();
      if ((field, wire) != (2, _wireBytes)) {
        entry.skip(wire);
        continue;
      }
      final (:match, :value, carried: carriedHere) = _domainOf(entry.nested());
      if (match == null || !attributes.every(carriedHere.contains)) continue;
      entries.add((match: match, value: value));
    }
  }
  return entries;
}

/// Those of [names], lowercased and in punycode, that [code] holds. Scans the
/// whole table, so run it off the UI isolate.
Set<String> geoSiteNamesHeld(Uint8List table, String code, Set<String> names) {
  final held = <String>{};
  for (final (:match, :value) in geoSiteEntriesOf(table, code)) {
    final wanted = value.toLowerCase();
    switch (match) {
      case GeoSiteMatch.plain:
        held.addAll(names.where((name) => name.contains(wanted)));
      case GeoSiteMatch.regex:
        if (_patternOf(value) case final pattern?) {
          held.addAll(names.where(pattern.hasMatch));
        }
      case GeoSiteMatch.zone:
        held.addAll(
          names.where((name) => name == wanted || name.endsWith('.$wanted')),
        );
      case GeoSiteMatch.name:
        if (names.contains(wanted)) held.add(wanted);
    }
  }
  return held;
}

/// The tables are written for RE2, and a pattern only it reads holds nothing.
RegExp? _patternOf(String value) {
  try {
    return RegExp(value);
  } on FormatException {
    return null;
  }
}

/// The match is null for a type this build does not know.
({GeoSiteMatch? match, String value, Set<String> carried}) _domainOf(
  _Reader domain,
) {
  var type = 0;
  var value = '';
  final carried = <String>{};
  while (!domain.done) {
    final (field, wire) = domain.key();
    switch ((field, wire)) {
      case (1, _wireVarint):
        type = domain.varint();
      case (2, _wireBytes):
        value = domain.string();
      case (3, _wireBytes):
        carried.add(
          _codeOf(domain.nested(), what: 'an attribute').toLowerCase(),
        );
      default:
        domain.skip(wire);
    }
  }
  return (
    match: GeoSiteMatch.values.elementAtOrNull(type),
    value: value,
    carried: carried,
  );
}

/// A `GeoSiteList` of [categories] in their order, each code as given.
Uint8List encodeGeoSiteTable(
  Map<String, List<(GeoSiteMatch, String)>> categories,
) {
  final table = BytesBuilder(copy: false);
  for (final MapEntry(key: code, value: domains) in categories.entries) {
    final site = BytesBuilder(copy: false)..add(_bytesField(1, code.codeUnits));
    for (final (match, value) in domains) {
      site.add(
        _bytesField(2, [
          if (match.index != 0) ...[
            1 << 3 | _wireVarint,
            ..._varint(match.index),
          ],
          ..._bytesField(2, value.codeUnits),
        ]),
      );
    }
    table.add(_bytesField(1, site.takeBytes()));
  }
  return table.takeBytes();
}

List<int> _bytesField(int field, List<int> value) => [
  ..._varint(field << 3 | _wireBytes),
  ..._varint(value.length),
  ...value,
];

List<int> _varint(int value) {
  final bytes = <int>[];
  var rest = value;
  while (rest >= 0x80) {
    bytes.add(rest & 0x7f | 0x80);
    rest >>= 7;
  }
  bytes.add(rest);
  return bytes;
}

const int _wireVarint = 0;
const int _wireFixed64 = 1;
const int _wireBytes = 2;
const int _wireFixed32 = 5;

/// Protobuf fixes no field order and a repeated scalar keeps its last value, so
/// the whole record is scanned without moving [record].
String _codeOf(_Reader record, {required String what}) {
  final scan = _Reader(record._bytes, record.position, record._end);
  String? code;
  while (!scan.done) {
    final (field, wire) = scan.key();
    if ((field, wire) == (1, _wireBytes)) {
      code = scan.string();
    } else {
      scan.skip(wire);
    }
  }
  return code ?? (throw GeoTableFormatException('$what has no code'));
}

final class _Reader {
  _Reader(this._bytes, this.position, this._end);

  final Uint8List _bytes;
  final int _end;
  int position;

  bool get done => position >= _end;

  (int field, int wire) key() {
    final key = varint();
    return (key >> 3, key & 7);
  }

  int varint() {
    var value = 0;
    var shift = 0;
    while (position < _end) {
      final byte = _bytes[position++];
      if (shift < 63) value |= (byte & 0x7f) << shift;
      if (byte & 0x80 == 0) return value;
      shift += 7;
    }
    throw const GeoTableFormatException('a varint runs past its message');
  }

  /// Moves this reader past the value.
  _Reader nested() {
    final length = varint();
    final start = position;
    final end = start + length;
    if (length < 0 || end > _end) {
      throw const GeoTableFormatException('a field runs past its message');
    }
    position = end;
    return _Reader(_bytes, start, end);
  }

  _Reader message({required int field, required String what}) {
    final (actual, wire) = key();
    if ((actual, wire) != (field, _wireBytes)) {
      throw GeoTableFormatException('$what is not where one was expected');
    }
    return nested();
  }

  String string() {
    final value = nested();
    return String.fromCharCodes(
      Uint8List.sublistView(_bytes, value.position, value._end),
    );
  }

  void skip(int wire) {
    switch (wire) {
      case _wireVarint:
        varint();
      case _wireFixed64:
        _advance(8);
      case _wireBytes:
        nested();
      case _wireFixed32:
        _advance(4);
      default:
        throw GeoTableFormatException('wire type $wire is not one of proto3');
    }
  }

  void _advance(int count) {
    if (position + count > _end) {
      throw const GeoTableFormatException('a field runs past its message');
    }
    position += count;
  }
}
