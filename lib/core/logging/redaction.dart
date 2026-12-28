import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart' show SecretKeyData;
import 'package:cryptography/dart.dart';
import 'package:meta/meta.dart';

const String redactedPlaceholder = '<redacted>';

/// What an alias says the hidden value was, the name is part of the tag.
enum _Alias {
  key,
  id,
  ip;

  /// Both spellings of a key give the same bytes, so the engine's hex line and
  /// the app's base64 one name the same peer.
  List<int> canonical(String match) => switch (this) {
    key => _keyBytes(match) ?? utf8.encode(match),
    id => utf8.encode(match.toLowerCase()),
    ip => utf8.encode(match.split('/').first.toLowerCase()),
  };
}

final class _Sensitive {
  _Sensitive(String pattern, this.alias, {bool caseSensitive = true})
    : pattern = RegExp(pattern, caseSensitive: caseSensitive);

  final RegExp pattern;

  /// Null where linking two lines tells nothing: a link is the access itself.
  final _Alias? alias;
}

final List<_Sensitive> _secretPatterns = <_Sensitive>[
  // Google's OAuth secret and XDRIVE tokens, before the key a token may contain.
  _Sensitive(r'\b(?:GOCSPX-|1//|ya29\.)[0-9A-Za-z_.-]{16,}', null),
  // S3 key ids of AWS and Yandex Cloud, other providers' go by field name.
  _Sensitive(r'\b(?:(?:AKIA|ASIA)[0-9A-Z]{16}|YC[A-Za-z0-9_-]{22,})\b', null),
  _Sensitive(
    r'(?<![A-Za-z0-9+/=])[A-Za-z0-9+/]{43}=(?![A-Za-z0-9+/=])',
    _Alias.key,
  ),
  // The same key as the engine's UAPI spells it.
  _Sensitive(r'\b[0-9A-Fa-f]{64}\b', _Alias.key),
  // XRay access ids, which the core quotes back in its errors.
  _Sensitive(
    r'\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-'
    r'[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b',
    _Alias.id,
  ),
  _Sensitive(
    r'\b(?:vpn|amnezia|vless|vmess|ss|trojan|hy2|hysteria2|https?)://\S+',
    null,
    caseSensitive: false,
  ),
];

final List<_Sensitive> _addressPatterns = <_Sensitive>[
  _Sensitive(r'\b\d{1,3}(?:\.\d{1,3}){3}(?:/\d{1,2})?\b', _Alias.ip),
  // `::` form first, or the full form splits `2001:db8:1:2::3` in two.
  _Sensitive(
    r'(?<![\w:])(?:[0-9A-Fa-f]{1,4}:)*[0-9A-Fa-f]{0,4}::[0-9A-Fa-f:]{0,39}',
    _Alias.ip,
  ),
  _Sensitive(r'\b(?:[0-9A-Fa-f]{1,4}:){3,7}[0-9A-Fa-f]{1,4}\b', _Alias.ip),
];

const int _aliasKeyLength = 32;

/// Lives exactly as long as the in-memory log it labels: a new one comes with
/// every clear, so a log kept from before cannot be matched to one after.
SecretKeyData? _aliasKey = _mintAliasKey();

SecretKeyData _mintAliasKey() {
  final random = Random.secure();
  return SecretKeyData([
    for (var i = 0; i < _aliasKeyLength; i++) random.nextInt(256),
  ]);
}

int _aliasGeneration = 0;

/// Another number means the same value has another alias.
int get logAliasGeneration => _aliasGeneration;

void rotateLogAliases() {
  _aliasKey = _mintAliasKey();
  _aliasGeneration++;
}

/// Null writes [redactedPlaceholder] for everything, as the corpus without a
/// key expects.
@visibleForTesting
set logAliasKey(List<int>? key) =>
    _aliasKey = key == null ? null : SecretKeyData(key);

/// Strips keys, config links and addresses so that no log line can identify a
/// user's traffic, leaving the same alias wherever the same value was.
/// Applied at the logging seam, never at the call site.
String redactSensitive(String value) => _redactWith(value, _aliasKey);

/// [redactSensitive] on another isolate, which mints a key of its own: this
/// one's is handed over so the aliases match the lines redacted here.
Future<String> redactSensitiveApart(String value) {
  final key = _aliasKey?.bytes;
  return Isolate.run(
    () => _redactWith(value, key == null ? null : SecretKeyData(key)),
  );
}

String _redactWith(String value, SecretKeyData? key) => [
  ..._secretPatterns,
  ..._addressPatterns,
].fold(value, (text, sensitive) => _replace(text, sensitive, key));

/// Strips only what grants access — keys, access identifiers, config links —
/// for text whose addresses are the point of reading it. No aliases: a config
/// is read whole, not matched against other lines.
String redactSecrets(String value) => _secretPatterns.fold(
  value,
  (text, sensitive) => _replace(text, sensitive, null),
);

String _replace(String text, _Sensitive sensitive, SecretKeyData? key) =>
    text.replaceAllMapped(sensitive.pattern, (match) {
      final alias = sensitive.alias;
      if (alias == null || key == null) return redactedPlaceholder;
      return _aliasOf(alias, match[0] ?? '', key);
    });

String _aliasOf(_Alias alias, String match, SecretKeyData key) {
  final mac = DartHmac.sha256().calculateMacSync(
    [...utf8.encode(alias.name), 0, ...alias.canonical(match)],
    secretKeyData: key,
    nonce: const <int>[],
  );
  final tag = mac.bytes
      .take(3)
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '<${alias.name}:$tag>';
}

List<int>? _keyBytes(String match) {
  if (match.length == 64) {
    return [
      for (var i = 0; i < 64; i += 2)
        int.parse(match.substring(i, i + 2), radix: 16),
    ];
  }
  try {
    return base64.decode(match);
  } on FormatException {
    return null;
  }
}
