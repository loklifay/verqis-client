import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

void main() {
  group('an algorithm given no random seeds its own', () {
    test('ECDSA signs and the signature verifies', () {
      final domain = ECCurve_secp256r1();
      final private = ECPrivateKey(BigInt.from(0x1234567), domain);
      final public = ECPublicKey(domain.G * private.d, domain);
      final message = Uint8List.fromList('verqis'.codeUnits);

      final signer = ECDSASigner(SHA256Digest())
        ..init(true, PrivateKeyParameter<ECPrivateKey>(private));
      final signature = signer.generateSignature(message);

      final Signer verifier = ECDSASigner(SHA256Digest())
        ..init(false, PublicKeyParameter<ECPublicKey>(public));
      expect(verifier.verifySignature(message, signature), isTrue);
    });

    test('EC key generation gives a key on the curve', () {
      final domain = ECCurve_secp256r1();
      final generator = ECKeyGenerator()
        ..init(ECKeyGeneratorParameters(domain));
      final pair = generator.generateKeyPair();

      expect(pair.publicKey.Q, domain.G * pair.privateKey.d);
    });

    test('RSA key generation gives a working key', () {
      final generator = RSAKeyGenerator()
        ..init(RSAKeyGeneratorParameters(BigInt.from(65537), 512, 12));
      final pair = generator.generateKeyPair();

      expect(pair.publicKey.modulus, pair.privateKey.modulus);
      expect(pair.publicKey.modulus!.bitLength, 512);
    });
  });
}
