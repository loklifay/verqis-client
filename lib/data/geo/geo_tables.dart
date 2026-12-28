import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../config/json_read.dart';
import 'geo_archive.dart';
import 'geo_sets.dart';
import 'geo_table_format.dart';
import '../../core/digest.dart';

enum GeoTableSource {
  geoip(
    repository: 'v2fly/geoip',
    asset: 'geoip.dat',
    stored: 'geoip.dat',
    licence: 'CC BY-SA 4.0',
  ),
  // The archive is 671 KB against 2 289 KB, and `dart:io` inflates it.
  geosite(
    repository: 'v2fly/domain-list-community',
    asset: 'dlc.dat.zip',
    insideArchive: 'dlc.dat',
    stored: 'geosite.dat',
    licence: 'MIT',
  );

  const GeoTableSource({
    required this.repository,
    required this.asset,
    required this.stored,
    required this.licence,
    this.insideArchive,
  });

  final String repository;

  final String asset;

  /// Null when [asset] is the table itself rather than an archive.
  final String? insideArchive;

  /// xray-core resolves `geoip:` and `geosite:` to these names.
  final String stored;
  final String licence;
}

typedef DownloadedGeoTable = ({String path, String release, String digest});

/// Table digests are of the trimmed stored files, which the desktop service is
/// compared against. [archiveDigest] is the one a release published.
@immutable
final class GeoTablesManifest {
  const GeoTablesManifest({
    required this.downloadedAt,
    required this.geoipRelease,
    required this.geositeRelease,
    required this.geoipDigest,
    required this.geositeDigest,
    required this.archiveDigest,
    required this.geoipBytes,
    required this.geositeBytes,
    required this.archiveBytes,
    required this.sets,
  });

  static const int _format = 2;

  final DateTime downloadedAt;
  final String geoipRelease;
  final String geositeRelease;
  final String geoipDigest;
  final String geositeDigest;
  final String archiveDigest;

  final int geoipBytes;
  final int geositeBytes;

  /// Not read by engines, later categories are cut out of it.
  final int archiveBytes;

  final GeoSets sets;

  int get bytes => geoipBytes + geositeBytes;

  int get storedBytes => bytes + archiveBytes;

  Map<String, Object?> toJson() => <String, Object?>{
    'format': _format,
    'downloadedAt': downloadedAt.toUtc().toIso8601String(),
    'geoipRelease': geoipRelease,
    'geositeRelease': geositeRelease,
    'geoipDigest': geoipDigest,
    'geositeDigest': geositeDigest,
    'archiveDigest': archiveDigest,
    'geoipBytes': geoipBytes,
    'geositeBytes': geositeBytes,
    'archiveBytes': archiveBytes,
    'countries': <String, Object?>{
      for (final code in sets.countries) code: sets.prefixesOf(code),
    },
    'availableCountries': <String, Object?>{
      for (final code in sets.availableCountries) code: sets.prefixesOf(code),
    },
    'categories': sets.categories,
    'carriedCategories': sets.carriedCategories,
  };

  /// Null for anything that is not a manifest this build wrote.
  static GeoTablesManifest? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    if (readInt(json, 'format') != _format) return null;
    final downloadedAt = DateTime.tryParse(
      readString(json, 'downloadedAt') ?? '',
    );
    final geoipRelease = readString(json, 'geoipRelease');
    final geositeRelease = readString(json, 'geositeRelease');
    final geoipDigest = readString(json, 'geoipDigest');
    final geositeDigest = readString(json, 'geositeDigest');
    final archiveDigest = readString(json, 'archiveDigest');
    final geoipBytes = readInt(json, 'geoipBytes');
    final geositeBytes = readInt(json, 'geositeBytes');
    final archiveBytes = readInt(json, 'archiveBytes');
    final countries = json['countries'];
    final available = json['availableCountries'];
    final categories = json['categories'];
    final carried = json['carriedCategories'];
    if (downloadedAt == null ||
        geoipRelease == null ||
        geositeRelease == null ||
        geoipDigest == null ||
        geositeDigest == null ||
        archiveDigest == null ||
        geoipBytes == null ||
        geositeBytes == null ||
        archiveBytes == null ||
        countries is! Map<String, Object?> ||
        available is! Map<String, Object?> ||
        categories is! List<Object?> ||
        carried is! List<Object?>) {
      return null;
    }

    final prefixes = <String, int>{
      ..._counted(available),
      ..._counted(countries),
    };
    return GeoTablesManifest(
      downloadedAt: downloadedAt,
      geoipRelease: geoipRelease,
      geositeRelease: geositeRelease,
      geoipDigest: geoipDigest,
      geositeDigest: geositeDigest,
      archiveDigest: archiveDigest,
      geoipBytes: geoipBytes,
      geositeBytes: geositeBytes,
      archiveBytes: archiveBytes,
      sets: GeoSets(
        countries: _counted(countries).keys.toList()..sort(),
        categories: _names(categories),
        carriedCategories: _names(carried),
        availableCountries: prefixes.keys.toList()..sort(),
        prefixes: prefixes,
      ),
    );
  }

  GeoTablesManifest withGeoSite({
    required Uint8List table,
    required List<String> carried,
  }) => GeoTablesManifest(
    downloadedAt: downloadedAt,
    geoipRelease: geoipRelease,
    geositeRelease: geositeRelease,
    geoipDigest: geoipDigest,
    geositeDigest: _digestOf(table),
    archiveDigest: archiveDigest,
    geoipBytes: geoipBytes,
    geositeBytes: table.length,
    archiveBytes: archiveBytes,
    sets: GeoSets(
      countries: sets.countries,
      categories: sets.categories,
      carriedCategories: carried,
      availableCountries: sets.availableCountries,
      prefixes: sets.prefixes,
    ),
  );

  static Map<String, int> _counted(Map<String, Object?> json) => <String, int>{
    for (final MapEntry(:key, :value) in json.entries)
      if (value is int) normalizeGeoCode(key): value,
  };

  static List<String> _names(List<Object?> json) => <String>[
    for (final name in json)
      if (name is String) normalizeGeoCode(name),
  ]..sort();
}

final class PreparedGeoTables {
  const PreparedGeoTables({
    required this.geoip,
    required this.geosite,
    required this.archive,
    required this.manifest,
  });

  final Uint8List geoip;
  final Uint8List geosite;

  /// Kept verified so a category named later is cut without a network.
  final Uint8List archive;

  final GeoTablesManifest manifest;
}

/// CPU-bound and synchronous, so run it on another isolate. Refused when a
/// [chosen] country is missing or a category in use that [previous] carried is
/// gone. A missing [named] code alone does not refuse.
Result<PreparedGeoTables> prepareGeoTables({
  required DownloadedGeoTable geoip,
  required DownloadedGeoTable geosite,
  required DateTime downloadedAt,
  required GeoSets? previous,
  required Set<String> chosen,
  required Set<String> named,
  required Set<String> categories,
}) {
  final Uint8List geoipWhole;
  final Uint8List archive;
  try {
    geoipWhole = File(geoip.path).readAsBytesSync();
    archive = File(geosite.path).readAsBytesSync();
  } on FileSystemException {
    return const Result.failure(
      GeoTablesFailure(GeoTablesFailureReason.storageFailed),
    );
  }

  if (_digestOf(geoipWhole) != geoip.digest ||
      _digestOf(archive) != geosite.digest) {
    return const Result.failure(
      GeoTablesFailure(GeoTablesFailureReason.digestMismatch),
    );
  }

  final Uint8List geoipTrimmed;
  final Uint8List geositeTrimmed;
  final GeoSets sets;
  try {
    final geositeWhole = _inflated(archive);
    geoipTrimmed = trimGeoTable(geoipWhole, <String>{...chosen, ...named});
    geositeTrimmed = trimGeoTable(geositeWhole, categories);
    final available = geoIpCodes(geoipWhole);
    sets = GeoSets(
      countries: _normalized(geoIpCodes(geoipTrimmed).keys),
      categories: _normalized(geoSiteCodes(geositeWhole).keys),
      carriedCategories: _normalized(geoSiteCodes(geositeTrimmed).keys),
      availableCountries: _normalized(available.keys),
      prefixes: <String, int>{
        for (final MapEntry(:key, :value) in available.entries)
          normalizeGeoCode(key): value,
      },
    );
  } on GeoTableFormatException {
    return const Result.failure(
      GeoTablesFailure(GeoTablesFailureReason.malformed),
    );
  } on GeoArchiveException {
    return const Result.failure(
      GeoTablesFailure(GeoTablesFailureReason.malformed),
    );
  }

  final missing = <String>[
    for (final code in chosen)
      if (!sets.knowsCountry(code)) 'geoip:${normalizeGeoCode(code)}',
    if (previous != null)
      for (final code in categories)
        if (previous.knowsCategory(code) && !sets.carriesCategory(code))
          'geosite:${geoCategoryOf(code)}',
  ]..sort();
  if (missing.isNotEmpty) {
    return Result.failure(
      GeoTablesFailure(
        GeoTablesFailureReason.setsMissing,
        detail: missing.toSet().join(', '),
      ),
    );
  }

  return Result.success(
    PreparedGeoTables(
      geoip: geoipTrimmed,
      geosite: geositeTrimmed,
      archive: archive,
      manifest: GeoTablesManifest(
        downloadedAt: downloadedAt,
        geoipRelease: geoip.release,
        geositeRelease: geosite.release,
        geoipDigest: _digestOf(geoipTrimmed),
        geositeDigest: _digestOf(geositeTrimmed),
        archiveDigest: geosite.digest,
        geoipBytes: geoipTrimmed.length,
        geositeBytes: geositeTrimmed.length,
        archiveBytes: archive.length,
        sets: sets,
      ),
    ),
  );
}

/// Re-cuts the categories table from the kept archive, which must match its
/// recorded digest. Run on another isolate.
Result<({Uint8List geosite, GeoTablesManifest manifest})> rebuildGeoSite({
  required Uint8List archive,
  required GeoTablesManifest manifest,
  required Set<String> categories,
}) {
  if (_digestOf(archive) != manifest.archiveDigest) {
    return const Result.failure(
      GeoTablesFailure(GeoTablesFailureReason.digestMismatch),
    );
  }

  final Uint8List trimmed;
  final List<String> carried;
  try {
    trimmed = trimGeoTable(_inflated(archive), categories);
    carried = _normalized(geoSiteCodes(trimmed).keys);
  } on GeoTableFormatException {
    return const Result.failure(
      GeoTablesFailure(GeoTablesFailureReason.malformed),
    );
  } on GeoArchiveException {
    return const Result.failure(
      GeoTablesFailure(GeoTablesFailureReason.malformed),
    );
  }

  return Result.success((
    geosite: trimmed,
    manifest: manifest.withGeoSite(table: trimmed, carried: carried),
  ));
}

Uint8List _inflated(Uint8List archive) => inflateGeoArchive(
  archive,
  expecting: GeoTableSource.geosite.insideArchive ?? '',
);

List<String> _normalized(Iterable<String> codes) =>
    <String>{for (final code in codes) normalizeGeoCode(code)}.toList()..sort();

String _digestOf(List<int> bytes) => sha256Hex(bytes);
