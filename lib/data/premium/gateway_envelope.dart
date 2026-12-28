import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:asn1lib/asn1lib.dart';
import 'package:pointycastle/export.dart';

/// One request sealed for the gateway, and what opens its answer.
final class GatewaySeal {
  GatewaySeal._(this.body, this._key, this._iv);

  /// A fresh AES key per request, sealed to the gateway with RSA PKCS#1 v1.5,
  /// the request itself under AES-256-CBC. The salt travels but the gateway
  /// derives nothing from it.
  factory GatewaySeal.of(
    Map<String, Object?> request, {
    required RSAPublicKey publicKey,
    Random? random,
  }) {
    final source = random ?? Random.secure();
    Uint8List bytes(int length) => Uint8List.fromList([
      for (var i = 0; i < length; i++) source.nextInt(256),
    ]);
    final key = bytes(32);
    final iv = bytes(32);
    final working = Uint8List.sublistView(iv, 0, 16);
    final rsa = PKCS1Encoding(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(publicKey));
    final sealedKey = rsa.process(
      utf8.encode(
        jsonEncode({
          'aes_key': base64.encode(key),
          'aes_iv': base64.encode(iv),
          'aes_salt': base64.encode(bytes(8)),
        }),
      ),
    );
    final payload = _cbc(
      encrypt: true,
      key: key,
      iv: working,
      data: utf8.encode(jsonEncode(request)),
    );
    final body = utf8.encode(
      jsonEncode({
        'key_payload': base64.encode(sealedKey),
        'api_payload': base64.encode(payload),
      }),
    );
    return GatewaySeal._(body, key, working);
  }

  /// What is posted.
  final Uint8List body;

  final Uint8List _key;
  final Uint8List _iv;

  /// The answer is the bare ciphertext under the same key, or null when it
  /// is not, as for an error the gateway did not seal.
  Object? open(List<int> answer) {
    try {
      return jsonDecode(
        utf8.decode(
          _cbc(
            encrypt: false,
            key: _key,
            iv: _iv,
            data: Uint8List.fromList(answer),
          ),
        ),
      );
    } on ArgumentError {
      return null;
    } on StateError {
      return null;
    } on FormatException {
      return null;
    }
  }
}

/// A `SubjectPublicKeyInfo` PEM. Throws [FormatException] on anything else.
RSAPublicKey readRsaPublicKey(String pem) {
  final body = pem
      .split('\n')
      .where((line) => !line.startsWith('-----'))
      .join()
      .trim();
  final info = ASN1Parser(base64.decode(body)).nextObject();
  if (info case ASN1Sequence(elements: [_, final ASN1BitString bits, ...])) {
    final content = bits.valueBytes();
    final key = ASN1Parser(
      Uint8List.fromList(content.first == 0 ? content.sublist(1) : content),
    ).nextObject();
    if (key case ASN1Sequence(
      elements: [final ASN1Integer modulus, final ASN1Integer exponent, ...],
    )) {
      return RSAPublicKey(
        modulus.valueAsBigInteger,
        exponent.valueAsBigInteger,
      );
    }
  }
  throw const FormatException('not an RSA SubjectPublicKeyInfo');
}

Uint8List _cbc({
  required bool encrypt,
  required Uint8List key,
  required Uint8List iv,
  required Uint8List data,
}) {
  final cipher =
      PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))..init(
        encrypt,
        PaddedBlockCipherParameters<CipherParameters, CipherParameters>(
          ParametersWithIV<KeyParameter>(KeyParameter(key), iv),
          null,
        ),
      );
  return cipher.process(data);
}
