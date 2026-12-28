import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:verqis_client/data/premium/gateway_envelope.dart';
import 'package:verqis_client/data/premium/gateway_identity.dart';

/// A small key of the gateway's shape, made once: the real one is public, but
/// only its owner can open what is sealed to it.
AsymmetricKeyPair<RSAPublicKey, RSAPrivateKey> _keyPair() {
  final random = FortunaRandom()
    ..seed(KeyParameter(Uint8List.fromList(List.filled(32, 7))));
  final generator = RSAKeyGenerator()
    ..init(
      ParametersWithRandom(
        RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
        random,
      ),
    );
  return generator.generateKeyPair();
}

Uint8List _cbc(bool encrypt, Uint8List key, Uint8List iv, Uint8List data) {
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

void main() {
  final pair = _keyPair();

  group('GatewaySeal', () {
    test('seals the session key to the gateway and the request under it', () {
      final seal = GatewaySeal.of(
        {'cli_name': 'Verqis'},
        publicKey: pair.publicKey,
        random: Random(1),
      );

      final outer = switch (jsonDecode(utf8.decode(seal.body))) {
        final Map<String, Object?> outer => outer,
        _ => fail('not an object'),
      };
      final rsa = PKCS1Encoding(RSAEngine())
        ..init(false, PrivateKeyParameter<RSAPrivateKey>(pair.privateKey));
      final session = switch (jsonDecode(
        utf8.decode(rsa.process(base64.decode('${outer['key_payload']}'))),
      )) {
        final Map<String, Object?> session => session,
        _ => fail('no session key'),
      };
      final key = base64.decode('${session['aes_key']}');
      final iv = base64.decode('${session['aes_iv']}');

      expect(key, hasLength(32));
      expect(iv, hasLength(32));
      expect(base64.decode('${session['aes_salt']}'), hasLength(8));
      expect(
        jsonDecode(
          utf8.decode(
            _cbc(
              false,
              key,
              Uint8List.sublistView(iv, 0, 16),
              base64.decode('${outer['api_payload']}'),
            ),
          ),
        ),
        {'cli_name': 'Verqis'},
      );

      final answer = _cbc(
        true,
        key,
        Uint8List.sublistView(iv, 0, 16),
        utf8.encode('{"http_status": 200}'),
      );
      expect(seal.open(answer), {'http_status': 200});
    });

    test('an answer not sealed with its key opens to nothing', () {
      final seal = GatewaySeal.of(
        const {},
        publicKey: pair.publicKey,
        random: Random(2),
      );

      expect(seal.open(utf8.encode('{"message": "internal error"}')), isNull);
    });

    test(
      'the key the build carries reads as an RSA key of 4096 bits',
      () {
        expect(GatewayIdentity.built?.publicKey.modulus?.bitLength, 4096);
      },
      skip: GatewayIdentity.built == null
          ? 'the build was given no gateway identity'
          : false,
    );
  });
}
