import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import '../../core/digest.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../config/json_read.dart';
import '../desktop/service_client.dart';
import '../desktop/service_protocol.dart';
import '../traffic/rule_list_store.dart';
import 'geo_store.dart';
import 'provider_geo_store.dart';
import 'provider_geo_tables.dart';

const AppLogger _logger = AppLogger('geo');

/// Bytes are handed over, not a path: a privileged process must not open a
/// path chosen by its caller.
final class ServiceGeoTables {
  const ServiceGeoTables(this._client);

  final ServiceClient _client;

  /// Null when the service holds no tables.
  Future<({String geoip, String geosite})?> held() async {
    final answer = await _client.call(ServiceProtocol.methodGeoStatus);
    final geoip = readString(answer, 'geoip');
    final geosite = readString(answer, 'geosite');
    if (geoip == null || geosite == null) return null;
    return (geoip: geoip, geosite: geosite);
  }

  /// Aside: tens of megabytes and a write to disk outlast the shared queue's
  /// deadline, and the uploads belong to the connection that sent them.
  Future<void> install(Uint8List geoip, Uint8List geosite) =>
      _client.callsAside((call) async {
        final geoipUpload = await _upload(call, geoip);
        final geositeUpload = await _upload(call, geosite);
        await call(ServiceProtocol.methodGeoInstall, <String, Object?>{
          'geoip': geoipUpload,
          'geosite': geositeUpload,
        });
      }, deadline: _uploadDeadline);

  Future<void> remove() => _client.call(ServiceProtocol.methodGeoRemove);

  /// The providers' tables the service holds beside the device's.
  Future<Set<ProviderGeoTableKey>> heldExtra() async {
    final answer = await _client.call(ServiceProtocol.methodGeoExtraStatus);
    return {
      for (final entry in readObjectList(answer, 'tables'))
        if ((_kindOf(readString(entry, 'kind')), readString(entry, 'digest'))
            case (final RuleKind kind, final String digest))
          (kind: kind, digest: digest),
    };
  }

  /// The largest table [installExtra] hands over.
  static const int extraTableCeiling = ServiceProtocol.maxUploadBytes;

  /// The service names the file by the digest it computes itself, which has
  /// to be the one [key] names, or a session would ask for a file not there.
  Future<void> installExtra(ProviderGeoTableKey key, Uint8List table) =>
      _client.callsAside((call) async {
        final upload = await _upload(call, table);
        final installed = await call(
          ServiceProtocol.methodGeoExtraInstall,
          <String, Object?>{'kind': key.kind.name, 'upload': upload},
        );
        if (readString(installed, 'digest') != key.digest) {
          throw const GeoTablesFailure(GeoTablesFailureReason.digestMismatch);
        }
      }, deadline: _uploadDeadline);

  static const Duration _uploadDeadline = Duration(minutes: 2);

  /// Raw bytes per piece: four thirds of it in base64 stay well under the
  /// service's cap on one request line.
  static const int uploadPieceBytes = 4 << 20;

  /// A request line is capped, so a table goes over in pieces and the digest
  /// of the whole closes it. A piece is encoded off this isolate once the
  /// service has reserved the room, the next one while this one is sent.
  static Future<int> _upload(ServiceCall call, Uint8List table) async {
    final begun = await call(
      ServiceProtocol.methodGeoUploadBegin,
      <String, Object?>{'size': table.length},
    );
    final upload =
        readInt(begun, 'upload') ??
        (throw const GeoTablesFailure(GeoTablesFailureReason.serviceRefused));
    final digest = Isolate.run(() => sha256Hex(table));
    Future<String>? next = table.isEmpty ? null : _encodedPiece(table, 0);
    try {
      for (var at = 0; at < table.length; at += uploadPieceBytes) {
        final piece = await next;
        final following = at + uploadPieceBytes;
        next = following < table.length
            ? _encodedPiece(table, following)
            : null;
        await call(ServiceProtocol.methodGeoUploadChunk, <String, Object?>{
          'upload': upload,
          'offset': at,
          'data': piece,
        });
      }
      await call(ServiceProtocol.methodGeoUploadCommit, <String, Object?>{
        'upload': upload,
        'sha256': await digest,
      });
    } finally {
      next?.ignore();
      digest.ignore();
    }
    return upload;
  }

  /// Handed over as transferable data, so the isolate gets the piece alone.
  static Future<String> _encodedPiece(Uint8List table, int at) {
    final piece = TransferableTypedData.fromList([
      Uint8List.sublistView(
        table,
        at,
        min(at + uploadPieceBytes, table.length),
      ),
    ]);
    return Isolate.run(() => base64Encode(piece.materialize().asUint8List()));
  }

  /// Everything else goes, except what the service's own session reads.
  Future<void> retainExtra(Set<ProviderGeoTableKey> kept) =>
      _client.call(ServiceProtocol.methodGeoExtraRetain, <String, Object?>{
        'tables': [
          for (final key in kept)
            <String, Object?>{'kind': key.kind.name, 'digest': key.digest},
        ],
      });

  static RuleKind? _kindOf(String? name) => switch (name) {
    'geoip' => RuleKind.geoip,
    'geosite' => RuleKind.geosite,
    _ => null,
  };
}

/// The provider tables and the list files a config names, written out once for
/// both.
typedef SessionFiles = ({Set<ProviderGeoTableKey> tables, Set<String> lists});

SessionFiles sessionFilesIn(Map<String, Object?> config) =>
    sessionFilesNamedIn(jsonEncode(config));

SessionFiles sessionFilesNamedIn(String encoded) => (
  tables: providerTablesInConfig(encoded),
  lists: ruleListsInConfig(encoded),
);

/// The service's own store of list files, uploaded as the tables are.
final class ServiceRuleLists {
  const ServiceRuleLists(this._client);

  final ServiceClient _client;

  /// Null from a service that keeps no lists.
  Future<Set<String>?> held() async {
    try {
      final answer = await _client.call(ServiceProtocol.methodRuleListsStatus);
      return readStringList(answer, 'digests').toSet();
    } on TunnelFailure catch (failure) {
      if (failure.reason != TunnelFailureReason.serviceOutdated) rethrow;
      return null;
    }
  }

  /// The service names the file by the digest it computes itself.
  Future<void> install(String digest, Uint8List list) =>
      _client.callsAside((call) async {
        final upload = await ServiceGeoTables._upload(call, list);
        final installed = await call(
          ServiceProtocol.methodRuleListsInstall,
          <String, Object?>{'upload': upload},
        );
        if (readString(installed, 'digest') != digest) {
          throw const GeoTablesFailure(GeoTablesFailureReason.digestMismatch);
        }
      }, deadline: ServiceGeoTables._uploadDeadline);

  /// Everything else goes, except what the service's own session reads.
  Future<void> retain(Set<String> kept) => _client.call(
    ServiceProtocol.methodRuleListsRetain,
    <String, Object?>{'digests': kept.toList()..sort()},
  );
}

/// Those of [named] the service lacks go over before a session reads them. A
/// service that keeps none had the lists left out of the config.
Future<void> handRuleListsToService(
  ServiceRuleLists service,
  RuleListStore store,
  Set<String> named,
) async {
  if (named.isEmpty) return;
  try {
    final held = await service.held();
    if (held == null) return;
    for (final digest in named.difference(held)) {
      final list = await store.read(digest);
      if (list == null) {
        throw const ConfigFailure(ConfigFailureReason.ruleListMissing);
      }
      await service.install(digest, list);
    }
  } on ConfigFailure {
    rethrow;
  } on AppFailure catch (failure) {
    _logger.failure('The service did not take a rule list', failure);
    throw const ConfigFailure(ConfigFailureReason.ruleListNotHanded);
  }
}

/// The service drops the lists nothing here names any more.
Future<void> retainRuleListsInService(
  ServiceRuleLists service,
  Set<String> kept,
) async {
  try {
    if (await service.held() == null) return;
    await service.retain(kept);
  } on AppFailure catch (failure) {
    _logger.failure('The service did not drop the unnamed rule lists', failure);
  }
}

/// Those [kept] the service lacks go over, the rest it drops. Called on every
/// service return too, as [mirrorGeoTablesToService] is.
Future<void> mirrorProviderTablesToService(
  ServiceGeoTables service,
  ProviderGeoTablesStore store,
  Set<ProviderGeoTableKey> kept,
) async {
  try {
    final held = await service.heldExtra();
    for (final key in kept.difference(held)) {
      final table = await store.read(key);
      // The service refuses an empty table.
      if (table == null || table.isEmpty) continue;
      await service.installExtra(key, table);
    }
    await service.retainExtra(kept);
  } on AppFailure catch (failure) {
    _logger.failure('The service did not take the provider tables', failure);
  }
}

/// Those of [named] the service lacks go over before a session reads them,
/// whatever the upkeep beside it has reached. Every way of starting one on
/// the desktop asks this first.
Future<void> handProviderTablesToService(
  ServiceGeoTables service,
  ProviderGeoTablesStore store,
  Set<ProviderGeoTableKey> named,
) async {
  if (named.isEmpty) return;
  try {
    final held = await service.heldExtra();
    for (final key in named.difference(held)) {
      final table = await store.read(key);
      if (table == null) {
        throw const ConfigFailure(ConfigFailureReason.providerTableMissing);
      }
      if (table.isEmpty) continue;
      await service.installExtra(key, table);
    }
  } on ConfigFailure {
    rethrow;
  } on AppFailure catch (failure) {
    _logger.failure('The service did not take a provider table', failure);
    throw const ConfigFailure(ConfigFailureReason.providerTableNotHanded);
  }
}

/// Called on every service return too: an uninstall removes the service's
/// ProgramData copy, silently unapplying country rules.
Future<Result<void>> mirrorGeoTablesToService(
  ServiceGeoTables service,
  GeoTablesStore store,
) async {
  try {
    final manifest = await store.read();
    if (manifest == null && !await store.absent()) {
      _logger.warning(
        'The local tables were not read, so the service keeps its copy',
      );
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.storageFailed),
      );
    }
    final held = await service.held();
    if (manifest == null) {
      if (held != null) await service.remove();
      return const Result.success(null);
    }
    if (held != null &&
        held.geoip == manifest.geoipDigest &&
        held.geosite == manifest.geositeDigest) {
      return const Result.success(null);
    }

    final tables = await store.readTables();
    if (tables == null) {
      return const Result.failure(
        GeoTablesFailure(GeoTablesFailureReason.storageFailed),
      );
    }
    await service.install(tables.geoip, tables.geosite);
    return const Result.success(null);
  } on AppFailure catch (failure) {
    _logger.failure('The service did not take the geo tables', failure);
    return const Result.failure(
      GeoTablesFailure(GeoTablesFailureReason.serviceRefused),
    );
  }
}
