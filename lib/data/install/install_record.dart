import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/service/service_container.dart';
import 'install_step.dart';

const AppLogger _logger = AppLogger('install');

const String installRecordKey = 'install.running';

/// That an installation was in flight when the process died. Stored in plain
/// preferences, so the credentials are deliberately absent.
final class InstallRecord {
  const InstallRecord({required this.wireName, required this.hostName});

  final String wireName;
  final String hostName;

  static InstallRecord? of(InstallJob job) => switch (job.target) {
    ProtocolInstall(:final container) => InstallRecord(
      wireName: container.wireName,
      hostName: job.hostName,
    ),
    ServiceInstall(:final service) => InstallRecord(
      wireName: service.wireName,
      hostName: job.hostName,
    ),
    // Builds nothing, so a run cut short leaves no half-built machine behind.
    ServerAdoption() => null,
  };

  InstallTarget? get target {
    final container = DockerContainer.fromWireName(wireName);
    if (container != null) return ProtocolInstall(container);
    for (final service in ServiceContainer.values) {
      if (service.wireName == wireName) return ServiceInstall(service);
    }
    return null;
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'container': wireName,
    'host': hostName,
  };

  static InstallRecord? fromJson(Map<String, Object?> json) {
    final wireName = json['container'];
    final hostName = json['host'];
    if (wireName is! String || hostName is! String) return null;
    if (wireName.isEmpty) return null;
    return InstallRecord(wireName: wireName, hostName: hostName);
  }
}

final class InstallRecords {
  const InstallRecords(this._preferences);

  final SharedPreferencesWithCache _preferences;

  InstallRecord? read() {
    final stored = _preferences.getString(installRecordKey);
    if (stored == null) return null;
    try {
      final decoded = jsonDecode(stored);
      if (decoded is! Map<String, Object?>) return null;
      return InstallRecord.fromJson(decoded);
    } on FormatException catch (error, stackTrace) {
      _logger.warning('The install note is not JSON', error, stackTrace);
      return null;
    }
  }

  Future<void> write(InstallRecord record) => _guard(
    () => _preferences.setString(installRecordKey, jsonEncode(record.toJson())),
  );

  Future<void> clear() => _guard(() => _preferences.remove(installRecordKey));

  Future<void> _guard(Future<void> Function() write) async {
    try {
      await write();
    } on Exception catch (error, stackTrace) {
      _logger.warning('Failed to keep the install note', error, stackTrace);
    }
  }
}
