import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../tunnel/tunnel_channel.dart';
import '../tunnel/xray_rejection.dart';
import 'xray_fingerprint.dart';
import 'json_read.dart';

const AppLogger _logger = AppLogger('import');

const List<String> _setPrefixes = <String>['geoip:', 'geosite:', 'ext:'];

/// The first core refusal as an import failure. Null also when the core cannot
/// be asked, e.g. before the service is installed: the registry has already
/// judged the names.
Future<ConfigFailure?> xrayRefusal(TunnelChannel channel, Server server) async {
  for (final container in server.containers) {
    final config = container.protocolConfig;
    if (config is! XrayProtocolConfig) continue;
    final native = config.clientConfig?.nativeConfig;
    if (native == null) continue;
    final document = xrayValidationDocument(native);
    if (document == null) continue;

    final XrayRejection? rejection;
    try {
      rejection = await channel.validateXray(document);
    } on AppFailure catch (failure, stackTrace) {
      _logger.failure(
        'The core could not be asked about an import',
        failure,
        stackTrace,
      );
      return null;
    }
    if (rejection == null) continue;
    _logger.warning(
      'The core refused ${rejection.section} of an import: '
      '${rejection.message}',
    );
    return ConfigFailure(
      ConfigFailureReason.xrayRejected,
      detail: rejection.tag.isEmpty
          ? rejection.section
          : '${rejection.section} (${rejection.tag})',
    );
  }
  return null;
}

/// Null when not a JSON object. Inbounds are dropped as every session replaces
/// them, geo sets as tables may arrive after import. A rule that loses a
/// matcher is dropped whole, as it would match more.
@visibleForTesting
String? xrayValidationDocument(String nativeConfig) {
  final decoded = decodeJsonObject(nativeConfig);
  if (decoded == null) return null;

  final document = Map<String, Object?>.of(decoded)..remove('inbounds');
  if (document['routing'] case final Map<String, Object?> routing) {
    if (routing['rules'] case final List<Object?> rules) {
      document['routing'] = <String, Object?>{
        ...routing,
        'rules': <Object?>[
          for (final rule in rules)
            if (rule is! Map<String, Object?>)
              rule
            else if (_withoutSets(rule)
                case (value: final Map<String, Object?> kept)
                when kept.length == rule.length)
              kept,
        ],
      };
    }
  }
  if (document['dns'] case final Map<String, Object?> dns) {
    document['dns'] = _withoutSets(dns)?.value;
  }
  return jsonEncode(document);
}

bool _namesSet(String value) {
  final lowered = value.trim().toLowerCase();
  return _setPrefixes.any(lowered.startsWith);
}

/// Null where it named nothing else. A key naming a set goes with its value.
({Object? value})? _withoutSets(Object? node) {
  switch (node) {
    case final String value when _namesSet(value):
      return null;
    case final List<Object?> entries:
      final kept = <Object?>[
        for (final entry in entries)
          if (_withoutSets(entry) case (:final value)) value,
      ];
      return kept.isEmpty && entries.isNotEmpty ? null : (value: kept);
    case final Map<String, Object?> fields:
      return (
        value: <String, Object?>{
          for (final MapEntry(:key, :value) in fields.entries)
            if (!_namesSet(key))
              if (_withoutSets(value) case (value: final kept)) key: kept,
        },
      );
    default:
      return (value: node);
  }
}

bool carriesXrayDocument(Server server) => server.containers.any(
  (container) => container.protocolConfig is XrayProtocolConfig,
);

/// The first XRay document of [server] greeting REALITY with a profile the
/// installed core refuses (#3413).
String? staleRealityFingerprintIn(Server server) {
  for (final container in server.containers) {
    final config = container.protocolConfig;
    if (config is! XrayProtocolConfig) continue;
    final native = config.clientConfig?.nativeConfig;
    if (native == null) continue;
    if (staleRealityFingerprintOf(native) case final String stale) return stale;
  }
  return null;
}
