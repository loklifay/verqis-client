import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import 'geo_tables.dart';
import '../../core/file_paths.dart';

const AppLogger _logger = AppLogger('geo');

/// On Android `filesDir/geo` is a contract: the XRay core and the classifier
/// open the tables there directly.
///
/// A new set is swapped in by renaming, so a reader never sees half of each.
final class GeoTablesStore {
  const GeoTablesStore(this._root);

  static const String directoryName = 'geo';
  static const String _manifestName = 'manifest.json';

  static String get archiveName => GeoTableSource.geosite.asset;

  /// Null where no plugin answers, which means no tables, not a broken store.
  final Future<Directory?> Function() _root;

  Future<Directory?> get _tables async {
    final root = await _root();
    if (root == null) return null;
    final tables = Directory(pathIn(root.path, directoryName));
    await _restoreInterruptedSwap(tables);
    return tables;
  }

  /// A swap stopped between its two renames leaves the old set beside an empty
  /// place. The old set is then the only whole one.
  Future<void> _restoreInterruptedSwap(Directory tables) async {
    final previous = _previous(tables);
    try {
      if (await tables.exists() || !await previous.exists()) return;
      await previous.rename(tables.path);
      _logger.warning('The tables were restored after an interrupted swap');
    } on FileSystemException catch (error) {
      _logger.warning('The interrupted swap was not undone', error);
    }
  }

  static Directory _partial(Directory tables) =>
      Directory('${tables.path}.partial');

  static Directory _previous(Directory tables) =>
      Directory('${tables.path}.old');

  /// Emptied by whoever downloaded into it.
  Future<Directory?> scratch() async {
    final tables = await _tables;
    if (tables == null) return null;
    final directory = Directory('${tables.path}.download');
    await directory.create(recursive: true);
    return directory;
  }

  Future<bool> reachable() async => await _tables != null;

  /// Whether nothing is installed for certain. [read] answers null for an
  /// unreadable or partial set too.
  Future<bool> absent() async {
    final tables = await _tables;
    if (tables == null) return false;
    try {
      return !await tables.exists() && !await _previous(tables).exists();
    } on FileSystemException catch (error) {
      _logger.warning('The tables directory could not be looked at', error);
      return false;
    }
  }

  /// Null when nothing is installed or the manifest is unreadable.
  Future<GeoTablesManifest?> read() async {
    final tables = await _tables;
    if (tables == null) return null;
    final manifest = File(pathIn(tables.path, _manifestName));
    try {
      if (!await manifest.exists()) return null;
      for (final source in GeoTableSource.values) {
        if (!await File(pathIn(tables.path, source.stored)).exists()) {
          _logger.warning('${source.stored} is missing beside its manifest');
          return null;
        }
      }
      return GeoTablesManifest.fromJson(
        jsonDecode(await manifest.readAsString()),
      );
    } on FileSystemException catch (error) {
      _logger.warning('The installed tables are unreadable', error);
      return null;
    } on FormatException catch (error) {
      _logger.warning('The manifest of the tables is not JSON', error);
      return null;
    }
  }

  /// For the copy the desktop service keeps.
  Future<({Uint8List geoip, Uint8List geosite})?> readTables() async {
    final tables = await _tables;
    if (tables == null) return null;
    try {
      return (
        geoip: await File(pathIn(tables.path, GeoTableSource.geoip.stored))
            .readAsBytes(),
        geosite: await File(pathIn(tables.path, GeoTableSource.geosite.stored))
            .readAsBytes(),
      );
    } on FileSystemException catch (error) {
      _logger.warning('The installed tables could not be read', error);
      return null;
    }
  }

  /// The country table alone, or null when absent or unreadable.
  Future<Uint8List?> readGeoIp() => _readTable(GeoTableSource.geoip);

  Future<Uint8List?> readGeoSite() => _readTable(GeoTableSource.geosite);

  Future<Uint8List?> _readTable(GeoTableSource source) async {
    final tables = await _tables;
    if (tables == null) return null;
    final file = File(pathIn(tables.path, source.stored));
    try {
      return await file.exists() ? await file.readAsBytes() : null;
    } on FileSystemException catch (error) {
      _logger.warning('The installed ${source.stored} was not read', error);
      return null;
    }
  }

  /// Null when absent, so a new category waits for a download.
  Future<Uint8List?> readArchive() async {
    final tables = await _tables;
    if (tables == null) return null;
    try {
      final archive = File(pathIn(tables.path, archiveName));
      return await archive.exists() ? await archive.readAsBytes() : null;
    } on FileSystemException catch (error) {
      _logger.warning('The kept archive could not be read', error);
      return null;
    }
  }

  Future<Result<void>> install(PreparedGeoTables prepared) async {
    final tables = await _tables;
    if (tables == null) {
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.storageFailed),
      );
    }
    final partial = _partial(tables);
    final previous = _previous(tables);
    try {
      if (!await tables.exists() && await previous.exists()) {
        _logger.warning('The tables set aside could not come back yet');
        return const Result.failure(
          GeoTablesFailure(GeoTablesFailureReason.storageFailed),
        );
      }
      for (final leftover in [partial, previous]) {
        if (await leftover.exists()) await leftover.delete(recursive: true);
      }
      await partial.create(recursive: true);
      await File(pathIn(partial.path, GeoTableSource.geoip.stored))
          .writeAsBytes(prepared.geoip, flush: true);
      await File(pathIn(partial.path, GeoTableSource.geosite.stored))
          .writeAsBytes(prepared.geosite, flush: true);
      await File(pathIn(partial.path, archiveName))
          .writeAsBytes(prepared.archive, flush: true);
      // Last: the manifest is what says the directory is whole.
      await File(pathIn(partial.path, _manifestName))
          .writeAsString(jsonEncode(prepared.manifest.toJson()), flush: true);

      if (await tables.exists()) await tables.rename(previous.path);
      await partial.rename(tables.path);
      if (await previous.exists()) await previous.delete(recursive: true);
      return const Result.success(null);
    } on FileSystemException catch (error) {
      _logger.warning('The tables were not installed', error);
      await _restoreInterruptedSwap(tables);
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.storageFailed),
      );
    }
  }

  /// Table before manifest: a reader in between sees more than described,
  /// costing a spare rebuild, not a session on a missing set.
  Future<Result<void>> replaceGeoSite(
    Uint8List table,
    GeoTablesManifest manifest,
  ) async {
    final tables = await _tables;
    if (tables == null) {
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.storageFailed),
      );
    }
    final stored = File(pathIn(tables.path, GeoTableSource.geosite.stored));
    final partial = File('${stored.path}.partial');
    try {
      await partial.writeAsBytes(table, flush: true);
      await partial.rename(stored.path);
      await File(pathIn(tables.path, _manifestName))
          .writeAsString(jsonEncode(manifest.toJson()), flush: true);
      return const Result.success(null);
    } on FileSystemException catch (error) {
      _logger.warning('The categories table was not rebuilt', error);
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.storageFailed),
      );
    }
  }

  Future<Result<void>> remove() async {
    final tables = await _tables;
    if (tables == null) {
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.storageFailed),
      );
    }
    try {
      for (final directory in [tables, _partial(tables), _previous(tables)]) {
        if (await directory.exists()) await directory.delete(recursive: true);
      }
      return const Result.success(null);
    } on FileSystemException catch (error) {
      _logger.warning('The tables were not removed', error);
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.storageFailed),
      );
    }
  }
}
