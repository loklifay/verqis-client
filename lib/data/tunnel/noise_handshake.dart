/// The initiation is the only WireGuard message a server answers, and only a
/// reply that verifies proves it holds the private key.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

const int _keyLength = 32;
const int _tagLength = 16;

const int initiationLength = 148;
const int responseLength = 92;
const int cookieReplyLength = 64;

/// MAC1 covers type, sender, ephemeral, static and timestamp.
const int _mac1Offset = 116;

const String _construction = 'Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s';
const String _identifier = 'WireGuard v1 zx2c4 Jason@zx2c4.com';
const String _mac1Label = 'mac1----';

/// 2^62 plus the ten seconds TAI led UTC by when TAI64 was defined.
const int _tai64Epoch = 0x400000000000000A;
const int _nanosecondWhitener = 0x1000000 - 1;

final Uint8List _zeroNonce = Uint8List(12);

/// Keeps the chaining state, so a response is verified rather than recognised
/// by its shape.
final class NoiseInitiation {
  const NoiseInitiation._(
    this.message,
    this.senderIndex,
    this._hash,
    this._chainKey,
    this._ephemeral,
    this._staticKeyPair,
    this._presharedKey,
  );

  /// MAC2 is left zero: a server wanting a cookie says so, proof enough.
  final Uint8List message;

  /// Echoed back by the server in its response.
  final int senderIndex;

  final Uint8List _hash;
  final Uint8List _chainKey;
  final SimpleKeyPair _ephemeral;
  final SimpleKeyPair _staticKeyPair;
  final Uint8List _presharedKey;

  /// The full Noise IK consume-response, so a spoofed packet cannot report a
  /// dead server alive.
  Future<bool> verifyResponse(Uint8List response) async {
    if (response.length < responseLength) return false;
    final ephemeral = Uint8List.sublistView(response, 12, 44);
    final empty = Uint8List.sublistView(response, 44, 60);

    var hash = await _hashOf(_hash, ephemeral);
    var chainKey = (await _kdf(_chainKey, ephemeral, 1)).single;

    for (final keyPair in <SimpleKeyPair>[_ephemeral, _staticKeyPair]) {
      final shared = await _sharedSecret(keyPair, ephemeral);
      if (shared == null) return false;
      chainKey = (await _kdf(chainKey, shared, 1)).single;
    }

    final derived = await _kdf(chainKey, _presharedKey, 3);
    hash = await _hashOf(hash, derived[1]);
    return await _open(derived[2], empty, hash) != null;
  }
}

/// Keys are base64. [messageType] is AmneziaWG's `H1` header, set before MAC1
/// is computed, or the peer drops it as «invalid mac1». Null for a key of the
/// wrong length or a low-order point.
Future<NoiseInitiation?> buildNoiseInitiation({
  required String clientPrivateKey,
  required String serverPublicKey,
  String? presharedKey,
  required int senderIndex,
  int messageType = messageTypeInitiation,
  DateTime? now,
}) async {
  final privateBytes = _decodeKey(clientPrivateKey);
  final serverPublic = _decodeKey(serverPublicKey);
  final psk = presharedKey == null || presharedKey.isEmpty
      ? Uint8List(_keyLength)
      : _decodeKey(presharedKey);
  if (privateBytes == null || serverPublic == null || psk == null) return null;

  final algorithm = X25519();
  final staticKeyPair = await algorithm.newKeyPairFromSeed(privateBytes);
  final staticPublic = (await staticKeyPair.extractPublicKey()).bytes;
  final ephemeral = await algorithm.newKeyPair();
  final ephemeralPublic = (await ephemeral.extractPublicKey()).bytes;

  var chainKey = await _hashOf(<int>[], _construction.codeUnits);
  var hash = await _hashOf(chainKey, _identifier.codeUnits);
  hash = await _hashOf(hash, serverPublic);

  final message = Uint8List(initiationLength);
  message.setRange(8, 40, ephemeralPublic);
  chainKey = (await _kdf(chainKey, ephemeralPublic, 1)).single;
  hash = await _hashOf(hash, ephemeralPublic);

  final toServer = await _sharedSecret(ephemeral, serverPublic);
  if (toServer == null) return null;
  var derived = await _kdf(chainKey, toServer, 2);
  chainKey = derived[0];
  final sealedStatic = await _seal(derived[1], staticPublic, hash);
  message.setRange(40, 88, sealedStatic);
  hash = await _hashOf(hash, sealedStatic);

  final betweenStatics = await _sharedSecret(staticKeyPair, serverPublic);
  if (betweenStatics == null) return null;
  derived = await _kdf(chainKey, betweenStatics, 2);
  chainKey = derived[0];
  final sealedTimestamp = await _seal(
    derived[1],
    tai64n(now ?? DateTime.now()),
    hash,
  );
  message.setRange(88, 116, sealedTimestamp);
  hash = await _hashOf(hash, sealedTimestamp);

  _putLittleEndian32(message, 0, messageType);
  _putLittleEndian32(message, 4, senderIndex);
  final mac1Key = await _hashOf(_mac1Label.codeUnits, serverPublic);
  final mac1 = await _keyedHash(
    mac1Key,
    Uint8List.sublistView(message, 0, _mac1Offset),
    _tagLength,
  );
  message.setRange(_mac1Offset, _mac1Offset + _tagLength, mac1);

  return NoiseInitiation._(
    message,
    senderIndex,
    hash,
    chainKey,
    ephemeral,
    staticKeyPair,
    psk,
  );
}

const int messageTypeInitiation = 1;
const int messageTypeResponse = 2;
const int messageTypeCookieReply = 3;

int readLittleEndian32(Uint8List bytes, int offset) =>
    bytes[offset] |
    bytes[offset + 1] << 8 |
    bytes[offset + 2] << 16 |
    bytes[offset + 3] << 24;

void _putLittleEndian32(Uint8List bytes, int offset, int value) {
  bytes[offset] = value & 0xff;
  bytes[offset + 1] = value >> 8 & 0xff;
  bytes[offset + 2] = value >> 16 & 0xff;
  bytes[offset + 3] = value >> 24 & 0xff;
}

/// TAI64N, big-endian. A server drops an initiation no newer than the last one
/// it saw, so a replay is useless.
Uint8List tai64n(DateTime now) {
  final milliseconds = now.toUtc().millisecondsSinceEpoch;
  final bytes = ByteData(12)
    ..setUint64(0, _tai64Epoch + milliseconds ~/ 1000)
    // Low 24 bits cleared, as `tai64n.stamp` does, against a timing channel.
    ..setUint32(8, milliseconds % 1000 * 1000000 & ~_nanosecondWhitener);
  return bytes.buffer.asUint8List();
}

Uint8List? _decodeKey(String value) {
  final Uint8List bytes;
  try {
    bytes = base64.decode(value.trim());
  } on FormatException {
    return null;
  }
  return bytes.length == _keyLength ? bytes : null;
}

/// Null for the all-zero secret of a low-order point.
Future<Uint8List?> _sharedSecret(
  SimpleKeyPair keyPair,
  List<int> remotePublicKey,
) async {
  final secret = await X25519().sharedSecretKey(
    keyPair: keyPair,
    remotePublicKey: SimplePublicKey(remotePublicKey, type: KeyPairType.x25519),
  );
  final bytes = Uint8List.fromList(await secret.extractBytes());
  return bytes.any((byte) => byte != 0) ? bytes : null;
}

Future<Uint8List> _hashOf(List<int> first, List<int> second) async =>
    Uint8List.fromList(
      (await Blake2s().hash(<int>[...first, ...second])).bytes,
    );

/// RFC 7693 keyed BLAKE2s, which WireGuard's MAC1 is, not an HMAC.
Future<Uint8List> _keyedHash(List<int> key, List<int> data, int length) async {
  final mac = await Blake2s(hashLengthInBytes: length)
      .calculateMac(data, secretKey: SecretKey(key));
  return Uint8List.fromList(mac.bytes);
}

/// Written out: `package:cryptography` reports a 32-byte BLAKE2s block, while
/// WireGuard's HMAC pads to 64.
Future<Uint8List> _hmac(List<int> key, List<int> data) async {
  const int block = 64;
  final inner = Uint8List(block);
  final outer = Uint8List(block);
  for (var index = 0; index < block; index++) {
    final byte = index < key.length ? key[index] : 0;
    inner[index] = byte ^ 0x36;
    outer[index] = byte ^ 0x5c;
  }
  return _hashOf(outer, await _hashOf(inner, data));
}

/// The first output is the new chain key.
Future<List<Uint8List>> _kdf(
  List<int> chainKey,
  List<int> input,
  int count,
) async {
  final seed = await _hmac(chainKey, input);
  final outputs = <Uint8List>[];
  var previous = const <int>[];
  for (var index = 1; index <= count; index++) {
    final next = await _hmac(seed, <int>[if (index > 1) ...previous, index]);
    outputs.add(next);
    previous = next;
  }
  return outputs;
}

Future<Uint8List> _seal(
  List<int> key,
  List<int> plainText,
  List<int> aad,
) async {
  final box = await Chacha20.poly1305Aead().encrypt(
    plainText,
    secretKey: SecretKey(key),
    nonce: _zeroNonce,
    aad: aad,
  );
  return Uint8List.fromList(<int>[...box.cipherText, ...box.mac.bytes]);
}

Future<Uint8List?> _open(
  List<int> key,
  Uint8List cipherText,
  List<int> aad,
) async {
  if (cipherText.length < _tagLength) return null;
  final split = cipherText.length - _tagLength;
  try {
    final plain = await Chacha20.poly1305Aead().decrypt(
      SecretBox(
        Uint8List.sublistView(cipherText, 0, split),
        nonce: _zeroNonce,
        mac: Mac(Uint8List.sublistView(cipherText, split)),
      ),
      secretKey: SecretKey(key),
      aad: aad,
    );
    return Uint8List.fromList(plain);
  } on SecretBoxAuthenticationError {
    return null;
  }
}
