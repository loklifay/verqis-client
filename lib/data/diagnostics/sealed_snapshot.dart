import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// The private half lives beside the release keystore, outside the
/// repositories.
const String diagnosticsPublicKey =
    'niYymGj/Z46hFesKwH/nS0WrbIsw9tamIzHpbpPIjjU=';

const String envelopeBegin = '-----BEGIN VERQIS DIAGNOSTICS-----';
const String envelopeEnd = '-----END VERQIS DIAGNOSTICS-----';

const String _version = 'v1';
const String _label = 'verqis-diagnostics-v1';
const int _keyLength = 32;
const int _nonceLength = 24;
const int _macLength = 16;
const int _lineLength = 76;

/// Hex of the first 8 bytes of the key's SHA-256, so old snapshots still name
/// their key after it changes.
Future<String> diagnosticsKeyId(List<int> publicKey) async {
  final digest = await Sha256().hash(publicKey);
  return digest.bytes
      .take(8)
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
}

/// A text envelope that survives being pasted into a chat.
Future<String> sealDiagnostics(
  String text, {
  required List<int> recipientPublicKey,
}) async {
  final keyId = await diagnosticsKeyId(recipientPublicKey);
  final header = '$_version $keyId';

  final ephemeral = await X25519().newKeyPair();
  final ephemeralPublic = await ephemeral.extractPublicKey();
  final sessionKey = await _sessionKey(
    await X25519().sharedSecretKey(
      keyPair: ephemeral,
      remotePublicKey: SimplePublicKey(
        recipientPublicKey,
        type: KeyPairType.x25519,
      ),
    ),
    keyId,
  );

  final box = await Xchacha20.poly1305Aead().encrypt(
    utf8.encode(text),
    secretKey: sessionKey,
    aad: utf8.encode(header),
  );

  final body = base64Url.encode([
    ...ephemeralPublic.bytes,
    ...box.nonce,
    ...box.cipherText,
    ...box.mac.bytes,
  ]);
  return [
    envelopeBegin,
    header,
    for (var start = 0; start < body.length; start += _lineLength)
      body.substring(start, (start + _lineLength).clamp(0, body.length)),
    envelopeEnd,
    '',
  ].join('\n');
}

sealed class OpenedDiagnostics {
  const OpenedDiagnostics();
}

final class DiagnosticsOpened extends OpenedDiagnostics {
  const DiagnosticsOpened(this.text);

  final String text;
}

/// No envelope between the markers, or one of a version this does not read.
final class DiagnosticsNotAnEnvelope extends OpenedDiagnostics {
  const DiagnosticsNotAnEnvelope(this.reason);

  final String reason;
}

/// Told by the key id before decrypting, so a changed key is not mistaken for
/// a damaged file.
final class DiagnosticsOtherRecipient extends OpenedDiagnostics {
  const DiagnosticsOtherRecipient({required this.sealedTo, required this.key});

  final String sealedTo;
  final String key;
}

final class DiagnosticsTampered extends OpenedDiagnostics {
  const DiagnosticsTampered();
}

/// Ignores everything outside the markers, and whitespace and chat-quote `>`
/// inside them.
Future<OpenedDiagnostics> openDiagnostics(
  String pasted, {
  required List<int> privateKey,
}) async {
  final begin = pasted.indexOf(envelopeBegin);
  final end = begin < 0 ? -1 : pasted.indexOf(envelopeEnd, begin);
  if (end < 0) return const DiagnosticsNotAnEnvelope('no envelope markers');

  final lines = pasted
      .substring(begin + envelopeBegin.length, end)
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'^[\s>]+|\s+$'), ''))
      .where((line) => line.isNotEmpty)
      .toList();
  if (lines.isEmpty) return const DiagnosticsNotAnEnvelope('no header');

  final header = lines.first.split(RegExp(r'\s+'));
  if (header.length != 2 || header.first != _version) {
    return DiagnosticsNotAnEnvelope('unknown header «${lines.first}»');
  }
  final sealedTo = header.last;

  final keyPair = await X25519().newKeyPairFromSeed(privateKey);
  final ownKeyId = await diagnosticsKeyId(
    (await keyPair.extractPublicKey()).bytes,
  );
  if (sealedTo != ownKeyId) {
    return DiagnosticsOtherRecipient(sealedTo: sealedTo, key: ownKeyId);
  }

  final Uint8List body;
  try {
    body = base64Url.decode(lines.skip(1).join().replaceAll(RegExp(r'\s'), ''));
  } on FormatException {
    return const DiagnosticsNotAnEnvelope('the body is not base64url');
  }
  if (body.length < _keyLength + _nonceLength + _macLength) {
    return const DiagnosticsNotAnEnvelope('the body is too short');
  }

  final sessionKey = await _sessionKey(
    await X25519().sharedSecretKey(
      keyPair: keyPair,
      remotePublicKey: SimplePublicKey(
        body.sublist(0, _keyLength),
        type: KeyPairType.x25519,
      ),
    ),
    sealedTo,
  );
  try {
    final clear = await Xchacha20.poly1305Aead().decrypt(
      SecretBox(
        body.sublist(_keyLength + _nonceLength, body.length - _macLength),
        nonce: body.sublist(_keyLength, _keyLength + _nonceLength),
        mac: Mac(body.sublist(body.length - _macLength)),
      ),
      secretKey: sessionKey,
      aad: utf8.encode('$_version $sealedTo'),
    );
    return DiagnosticsOpened(utf8.decode(clear));
  } on SecretBoxAuthenticationError {
    return const DiagnosticsTampered();
  }
}

Future<SecretKey> _sessionKey(SecretKey shared, String keyId) =>
    Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      nonce: _hexBytes(keyId),
      info: utf8.encode(_label),
    );

List<int> _hexBytes(String hex) => [
  for (var index = 0; index + 1 < hex.length; index += 2)
    int.parse(hex.substring(index, index + 2), radix: 16),
];
