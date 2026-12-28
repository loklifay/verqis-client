import 'dart:convert';

import 'package:meta/meta.dart';

import 'json_read.dart';

@immutable
final class XrayBadParameter {
  const XrayBadParameter(this.parameter);

  /// As the document spells it. An identifier, never translated.
  final String parameter;

  @override
  bool operator ==(Object other) =>
      other is XrayBadParameter && other.parameter == parameter;

  @override
  int get hashCode => Object.hash(XrayBadParameter, parameter);

  @override
  String toString() => 'XrayBadParameter($parameter)';
}

/// Refused at import, as the engine fails silently inside the service,
/// typically on a `vless://` line truncated in transit. Only the wire format is
/// checked, as the fingerprint list lives in the core. Outbounds only.
XrayBadParameter? invalidRealityParameter(Map<String, Object?> document) {
  for (final outbound in readObjectList(document, 'outbounds')) {
    final stream = readObject(outbound, 'streamSettings');
    if (readString(stream, 'security')?.toLowerCase() != 'reality') continue;

    final settings = readObject(stream, 'realitySettings');
    final problem = _checkedSettings(settings);
    if (problem != null) return problem;
  }
  return null;
}

XrayBadParameter? _checkedSettings(Map<String, Object?> settings) {
  // Newer cores call it `password`.
  final publicKey =
      readString(settings, 'publicKey') ?? readString(settings, 'password');
  if (publicKey == null || !_isKey(publicKey)) {
    return const XrayBadParameter('publicKey');
  }

  final shortId = readString(settings, 'shortId') ?? '';
  if (!_isShortId(shortId)) return const XrayBadParameter('shortId');

  final spiderX = readString(settings, 'spiderX') ?? '';
  if (spiderX.isNotEmpty && !spiderX.startsWith('/')) {
    return const XrayBadParameter('spiderX');
  }

  final verify = readString(settings, 'mldsa65Verify') ?? '';
  if (verify.isNotEmpty && !_isKey(verify, bytes: 1952)) {
    return const XrayBadParameter('mldsa65Verify');
  }
  return null;
}

/// Unpadded base64url, as the core decodes it: 32 bytes for X25519, 1952 for
/// an ML-DSA-65 public key.
bool _isKey(String value, {int bytes = 32}) {
  if (value.length != (bytes * 4 / 3).ceil()) return false;
  try {
    return base64Url.decode(base64Url.normalize(value)).length == bytes;
  } on FormatException {
    return false;
  }
}

/// Hex, even length, at most the eight bytes the handshake carries.
bool _isShortId(String value) =>
    value.length <= 16 &&
    value.length.isEven &&
    RegExp(r'^[0-9a-fA-F]*$').hasMatch(value);
