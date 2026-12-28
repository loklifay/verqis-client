import 'dart:convert';

import '../../domain/protocol/protocol_config.dart';
import 'config_keys.dart';
import 'json_read.dart';
import 'xray_settings.dart';

const Map<String, String> _settingsOfSecurity = <String, String>{
  'tls': 'tlsSettings',
  'reality': 'realitySettings',
};

/// Every TLS or REALITY outbound that names no fingerprint gets the browser's:
/// without one the core greets with Go's own, which DPI tells apart. A
/// fingerprint the config names is kept.
Map<String, Object?> withBrowserFingerprint(Map<String, Object?> document) {
  final outbounds = document['outbounds'];
  if (outbounds is! List<Object?>) return document;
  return <String, Object?>{
    ...document,
    'outbounds': <Object?>[
      for (final outbound in outbounds)
        outbound is Map<String, Object?>
            ? _fingerprinted(outbound, XrayDefaults.fingerprint, keep: true)
            : outbound,
    ],
  };
}

/// The fingerprint the first TLS or REALITY outbound greets with. Null where
/// none names one.
String? xrayFingerprintOf(String nativeConfig) {
  final document = decodeJsonObject(nativeConfig);
  if (document == null) return null;
  for (final outbound in readObjectList(document, 'outbounds')) {
    final stream = readObject(outbound, 'streamSettings');
    final key = _settingsOfSecurity[readString(stream, 'security')];
    if (key == null) continue;
    return readString(readObject(stream, key), 'fingerprint');
  }
  return null;
}

/// Older browser profiles, on which REALITY of a core from v26.10.31 on
/// answers with the cover site's own certificate and nothing passes. Reported
/// in upstream #3413 and #3450. `random` is excluded, it got through once in eight.
const Set<String> staleRealityFingerprints = <String>{
  'hellochrome_120',
  'hellofirefox_120',
  'hellochrome_102',
  'hellochrome_106_shuffle',
  'ios',
  'edge',
  'android',
  'qq',
  '360',
  'random',
};

/// The fingerprint of the first REALITY outbound when it is one of those.
String? staleRealityFingerprintOf(String nativeConfig) {
  final document = decodeJsonObject(nativeConfig);
  if (document == null) return null;
  for (final outbound in readObjectList(document, 'outbounds')) {
    final stream = readObject(outbound, 'streamSettings');
    if (readString(stream, 'security') != 'reality') continue;
    final fingerprint = readString(
      readObject(stream, 'realitySettings'),
      'fingerprint',
    );
    return staleRealityFingerprints.contains(fingerprint) ? fingerprint : null;
  }
  return null;
}

/// Client-side only: REALITY and TLS servers never check the greeting, so the
/// access stays valid. An undecodable document is returned as it came.
String withXrayFingerprint(String nativeConfig, String fingerprint) {
  final document = decodeJsonObject(nativeConfig);
  if (document == null) return nativeConfig;
  final outbounds = document['outbounds'];
  if (outbounds is! List<Object?>) return nativeConfig;
  return jsonEncode(<String, Object?>{
    ...document,
    'outbounds': <Object?>[
      for (final outbound in outbounds)
        outbound is Map<String, Object?>
            ? _fingerprinted(outbound, fingerprint, keep: false)
            : outbound,
    ],
  });
}

/// Null without a client document. The server half follows where it is ours,
/// so a later rewrite of the container issues the same greeting.
XrayProtocolConfig? xrayConfigWithFingerprint(
  XrayProtocolConfig config,
  String fingerprint,
) {
  final client = config.clientConfig;
  if (client == null) return null;
  return XrayProtocolConfig(
    server: readBool(config.server, ConfigKeys.isThirdPartyConfig) == true
        ? config.server
        : <String, Object?>{
            ...config.server,
            XraySettingKeys.fingerprint: fingerprint,
          },
    client: config.client,
    protocolName: config.protocolName,
    clientConfig: client.copyWith(
      nativeConfig: withXrayFingerprint(client.nativeConfig, fingerprint),
    ),
  );
}

Map<String, Object?> _fingerprinted(
  Map<String, Object?> outbound,
  String fingerprint, {
  required bool keep,
}) {
  final stream = readObject(outbound, 'streamSettings');
  final key = _settingsOfSecurity[readString(stream, 'security')];
  if (key == null) return outbound;
  final settings = readObject(stream, key);
  if (keep && readString(settings, 'fingerprint') != null) return outbound;
  return <String, Object?>{
    ...outbound,
    'streamSettings': <String, Object?>{
      ...stream,
      key: <String, Object?>{...settings, 'fingerprint': fingerprint},
    },
  };
}
