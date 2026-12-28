import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/errors.dart';
import '../../domain/server/multihop.dart';
import '../geo/geo_table_format.dart';

/// What leaves from the entry, its addresses taken out of the device's country
/// [table] now: the server keeps no tables. Scans the table, so run it off the
/// UI isolate.
ChainStay chainStayOf({
  required Uint8List? table,
  List<String> countries = const [],
  List<String> subnets = const [],
}) {
  if (countries.isEmpty && subnets.isEmpty) return ChainStay.none;
  final ranges = table == null
      ? const <String, List<String>>{}
      : geoIpRangesOf(table, countries.toSet());
  for (final country in countries) {
    if (ranges[country]?.isEmpty ?? true) {
      throw GeoTablesFailure(
        GeoTablesFailureReason.setsMissing,
        detail: country.toUpperCase(),
      );
    }
  }
  return ChainStay(
    countries: countries,
    subnets: subnets,
    packedRanges: packRanges({
      for (final country in countries) ...?ranges[country],
      ...subnets,
    }),
  );
}

/// One range a line, as the hook unpacks it with `base64 -d | gunzip`.
String packRanges(Iterable<String> ranges) => base64.encode(
  gzip.encode(ascii.encode([for (final range in ranges) '$range\n'].join())),
);

List<String> unpackRanges(String packed) => packed.isEmpty
    ? const []
    : const LineSplitter().convert(
        ascii.decode(gzip.decode(base64.decode(packed))),
      );
