import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:meta/meta.dart';

import '../config/json_read.dart';

/// What an `incy://` link carries. Its scheme is never registered here, the
/// link arrives pasted or scanned.
sealed class IncyLink {
  const IncyLink();
}

/// `add/` with an address, or `crypt1/`.
@immutable
final class IncySubscription extends IncyLink {
  const IncySubscription({required this.address, this.name});

  final String address;

  /// What `crypt1` names the provider, the group's name until its title comes.
  final String? name;
}

/// `import/`, or `add/` with anything but an address: one config, a `.conf`
/// that may be base64, or several links.
@immutable
final class IncyImport extends IncyLink {
  const IncyImport(this.data);

  final String data;
}

const String _scheme = 'incy://';

bool isIncyLink(String text) => text.trim().toLowerCase().startsWith(_scheme);

/// Null for an action this client has nothing for, and for a `crypt1` payload
/// that does not open.
Future<IncyLink?> readIncyLink(String text) async {
  final trimmed = text.trim();
  if (!isIncyLink(trimmed)) return null;
  final rest = trimmed.substring(_scheme.length);
  final slash = rest.indexOf('/');
  if (slash < 0) return null;
  final payload = rest.substring(slash + 1);
  if (payload.isEmpty) return null;
  return switch (rest.substring(0, slash).toLowerCase()) {
    'add' => switch (_unescaped(payload)) {
      final data when data.toLowerCase().startsWith('https://') =>
        IncySubscription(address: data),
      final data => IncyImport(data),
    },
    'import' => IncyImport(_unescaped(payload)),
    'crypt1' => _crypt1(payload),
    _ => null,
  };
}

/// A link inside the path is escaped whole, or not at all. One that is not
/// keeps the escapes of its own query.
String _unescaped(String payload) {
  if (payload.contains('://')) return payload;
  try {
    return Uri.decodeComponent(payload);
  } on ArgumentError {
    return payload;
  }
}

/// INCY's published K1 (`@incy/link-encoder`, MIT), checked against its pinned
/// vector: obfuscation every INCY client carries, not a secret.
const List<int> _crypt1Key = [
  0xf6, 0xd4, 0x0e, 0xa0, 0xc8, 0xa8, 0x89, 0x9d, //
  0x7c, 0x68, 0x2d, 0x09, 0xba, 0x0d, 0x41, 0x65,
  0xdf, 0xe2, 0xb3, 0xdd, 0x45, 0xe6, 0xbb, 0x3e,
  0x25, 0xcb, 0x23, 0x3c, 0xf0, 0x0c, 0x24, 0x62,
];

const int _nonceLength = 12;
const int _tagLength = 16;

/// `base64url(iv || ciphertext || tag)` around `{"url", "v", "n"?}`.
Future<IncySubscription?> _crypt1(String payload) async {
  final List<int> wire;
  try {
    wire = base64Url.decode(base64Url.normalize(payload.replaceAll('/', '')));
  } on FormatException {
    return null;
  }
  if (wire.length <= _nonceLength + _tagLength) return null;

  final List<int> clear;
  try {
    clear = await AesGcm.with256bits().decrypt(
      SecretBox(
        wire.sublist(_nonceLength, wire.length - _tagLength),
        nonce: wire.sublist(0, _nonceLength),
        mac: Mac(wire.sublist(wire.length - _tagLength)),
      ),
      secretKey: SecretKey(_crypt1Key),
    );
  } on SecretBoxAuthenticationError {
    return null;
  }

  final decoded = decodeJsonObject(utf8.decode(clear, allowMalformed: true));
  if (decoded == null) return null;
  final address = readString(decoded, 'url')?.trim();
  if (address == null || address.isEmpty) return null;
  final name = readString(decoded, 'n')?.trim();
  return IncySubscription(
    address: address,
    name: name == null || name.isEmpty ? null : name,
  );
}
