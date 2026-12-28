import 'package:meta/meta.dart';

import 'json_read.dart';
import 'xray_outbound_migration.dart';
import 'xray_registry.dart';

/// Checked at import, while the person who pasted the link can still act,
/// rather than when the engine refuses it from inside the service.
@immutable
final class XrayUnsupported {
  const XrayUnsupported({required this.feature, required this.removedUpstream});

  /// As the document spells it. An identifier, never translated.
  final String feature;

  /// Dropped by xray-core itself, so rebuilding with a longer registry would
  /// not bring it back.
  final bool removedUpstream;

  @override
  bool operator ==(Object other) =>
      other is XrayUnsupported &&
      other.feature == feature &&
      other.removedUpstream == removedUpstream;

  @override
  int get hashCode => Object.hash(feature, removedUpstream);

  @override
  String toString() =>
      'XrayUnsupported($feature, removedUpstream: $removedUpstream)';
}

/// Null when all of it runs. Every outbound is checked: xray-core builds the
/// whole document, so an unused fallback fails it just the same.
XrayUnsupported? unsupportedXrayFeature(Map<String, Object?> document) {
  for (final section in xrayUnsupportedSections.keys) {
    if (document.containsKey(section)) return _named(section);
  }
  // A Lua file on the author's disk, and the engines carry no Lua.
  for (final section in const ['routing', 'dns']) {
    if (readString(readObject(document, section), 'script')?.isNotEmpty ??
        false) {
      return _named('$section.script');
    }
  }

  for (final inbound in readObjectList(document, 'inbounds')) {
    final problem = _endpoint(inbound, xrayInboundProtocols);
    if (problem != null) return problem;
  }
  for (final outbound in readObjectList(document, 'outbounds')) {
    final problem = _endpoint(outbound, xrayOutboundProtocols);
    if (problem != null) return problem;
  }
  return null;
}

XrayUnsupported? _endpoint(
  Map<String, Object?> endpoint,
  Set<String> protocols,
) {
  final protocol = readString(endpoint, 'protocol')?.toLowerCase();
  if (protocol != null && !protocols.contains(protocol)) {
    return _named(protocol);
  }

  // It hands the server a way into this device and the network it is on.
  if (readObject(currentProxy(endpoint), 'settings')['reverse'] != null) {
    return _named('vless reverse');
  }

  final stream = readObject(endpoint, 'streamSettings');
  if (stream.isEmpty) return null;

  // Absent `network` is RAW and absent `security` is none, both registered.
  final network = readString(stream, 'network')?.toLowerCase();
  if (network != null && !xrayNetworks.contains(network)) {
    return _named(network);
  }

  // `local` is a folder on this device, meant for testing the transport.
  if (network == 'xdrive' &&
      readString(readObject(stream, 'xdriveSettings'), 'service') == 'local') {
    return _named('xdrive local');
  }

  final security = readString(stream, 'security')?.toLowerCase();
  if (security != null && !xraySecurities.contains(security)) {
    return _named(security);
  }

  if (readObject(stream, 'tlsSettings')['allowInsecure'] == true) {
    return _named('allowInsecure');
  }

  final kcp = readObject(stream, 'kcpSettings');
  for (final key in const ['seed', 'header']) {
    if (kcp.containsKey(key)) return _named('kcpSettings.$key');
  }

  final finalmask = readObject(stream, 'finalmask');
  for (final mask in [
    ...readObjectList(finalmask, 'tcp'),
    ...readObjectList(finalmask, 'udp'),
  ]) {
    if (readString(readObject(mask, 'settings'), 'script') != null) {
      return _named('finalmask script');
    }
  }
  return null;
}

XrayUnsupported? _named(String feature) => XrayUnsupported(
  feature: feature,
  removedUpstream: xrayRemovedUpstream.containsKey(feature),
);
