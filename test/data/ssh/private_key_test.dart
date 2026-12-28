import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/private_key.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

import 'closed_key_fixture.dart';

/// The PKCS#8 fixtures were written by OpenSSL 3.5.7 from throwaway keys.
/// The RSA key is checked against its `.pub` and its own arithmetic.
void main() {
  group('PKCS#8', () {
    test(
      'an RSA key in the clear keeps its public half and its factors',
      () async {
        final pair = await _readSingle(_rsaPkcs8);
        expect(pair, isA<RsaPrivateKey>());
        _expectConsistentRsa(pair as RsaPrivateKey);
        expect(pair.toPublicKey().encode(), base64.decode(_rsaPublicBlob));
      },
    );

    test(
      'an encrypted RSA key comes out identical to the one in the clear',
      () async {
        final clear = await _readSingle(_rsaPkcs8) as RsaPrivateKey;
        final decrypted = await _readSingle(
          _rsaPkcs8Encrypted,
          passphrase: _passphrase,
        ) as RsaPrivateKey;
        expect(decrypted.n, clear.n);
        expect(decrypted.e, clear.e);
        expect(decrypted.d, clear.d);
        expect(decrypted.p, clear.p);
        expect(decrypted.q, clear.q);
      },
    );

    test('a wrong passphrase is a failure rather than a broken key', () {
      expect(
        () => readablePrivateKey(_rsaPkcs8Encrypted, passphrase: 'not it'),
        throwsA(const SshFailure(SshFailureReason.privateKeyUnreadable)),
      );
    });

    test(
      'an elliptic curve key keeps the scalar that makes its point',
      () async {
        final pair = await _readSingle(_ecPkcs8);
        expect(pair, isA<OpenSSHEcdsaKeyPair>());
        final ecdsa = pair as OpenSSHEcdsaKeyPair;
        expect(ecdsa.curveId, 'nistp256');
        expect((ECCurve_secp256r1().G * ecdsa.d)!.getEncoded(false), ecdsa.q);
      },
    );

    test('an Ed25519 key gets the public key PKCS#8 does not carry', () async {
      final pair = await _readSingle(_ed25519Pkcs8) as OpenSSHEd25519KeyPair;
      expect(_hex(pair.publicKey), _ed25519PublicKey);
      expect(pair.privateKey.length, 64);
      expect(pair.privateKey.sublist(32), pair.publicKey);
    });

    test('an algorithm nothing here signs with is named as unsupported', () {
      expect(
        () => readablePrivateKey(_x25519Pkcs8),
        throwsA(const SshFailure(SshFailureReason.privateKeyFormatUnsupported)),
      );
    });
  });

  group('what reaches dartssh2 unchanged', () {
    test('a format it already reads travels with its passphrase', () async {
      const pem =
          '-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n'
          '-----END OPENSSH PRIVATE KEY-----';
      final key = await readablePrivateKey(pem, passphrase: 'secret');
      expect(key.pem, pem);
      expect(key.passphrase, 'secret');
    });

    test('a converted key travels without one', () async {
      final key = await readablePrivateKey(
        _rsaPkcs8Encrypted,
        passphrase: _passphrase,
      );
      expect(key.passphrase, isNull);
    });

    test('a PEM of a kind nobody reads is named as unsupported', () {
      expect(
        () => readablePrivateKey(
          '-----BEGIN DSA PRIVATE KEY-----\nAAAA\n'
          '-----END DSA PRIVATE KEY-----',
        ),
        throwsA(const SshFailure(SshFailureReason.privateKeyFormatUnsupported)),
      );
    });
  });

  group('telling a key from a password', () {
    test('a PuTTY file is a key even without a PEM header', () {
      expect(isPrivateKey('PuTTY-User-Key-File-3: ssh-rsa\n'), isTrue);
    });

    test('a password is not', () {
      expect(isPrivateKey('hunter2'), isFalse);
      expect(isEncryptedPrivateKey('hunter2'), isFalse);
    });

    test('an encrypted PKCS#8 key asks for a passphrase', () {
      expect(isEncryptedPrivateKey(_rsaPkcs8Encrypted), isTrue);
      expect(isEncryptedPrivateKey(_rsaPkcs8), isFalse);
    });

    test('nothing thrown at whatever was pasted', () {
      for (final text in <String>[
        '-----BEGIN PRIVATE KEY-----\nnot base64 !!\n-----END PRIVATE KEY-----',
        '-----BEGIN ENCRYPTED PRIVATE KEY-----\n-----END ENCRYPTED PRIVATE KEY-----',
        '-----BEGIN OPENSSH PRIVATE KEY-----\n???\n-----END OPENSSH PRIVATE KEY-----',
        'PuTTY-User-Key-File-9: nonsense\n',
        '',
      ]) {
        expect(() => isEncryptedPrivateKey(text), returnsNormally);
      }
    });
  });

  group('what the line under the field says', () {
    test('a password is not a key and says nothing', () {
      expect(describePrivateKey('hunter2'), isNull);
      expect(describePrivateKey(''), isNull);
    });

    test('an RSA key names its size and its shape', () {
      final key = describePrivateKey(_rsaPkcs8)!;
      expect(key.label, 'RSA 3072 · PKCS#8');
      expect(key.encrypted, isFalse);
      expect(key.supported, isTrue);
    });

    test('a closed PKCS#8 key names the shape it can and no more', () {
      final key = describePrivateKey(_rsaPkcs8Encrypted)!;
      expect(key.label, 'PKCS#8');
      expect(key.encrypted, isTrue);
      expect(key.supported, isTrue);
    });

    test('the curve and Ed25519 are named too', () {
      expect(describePrivateKey(_ecPkcs8)!.label, 'ECDSA · PKCS#8');
      expect(describePrivateKey(_ed25519Pkcs8)!.label, 'Ed25519 · PKCS#8');
    });

    test(
      'a converted key reads back as the OpenSSH container it became',
      () async {
        final converted = await readablePrivateKey(_ed25519Pkcs8);
        expect(describePrivateKey(converted.pem)!.label, 'Ed25519 · OpenSSH');
      },
    );

    // `dartssh2` decrypts the legacy header for PKCS#1 and not for SEC1.
    test('a closed SEC1 key is named as a format nothing here reads', () {
      final key = describePrivateKey(_ecSec1Encrypted)!;
      expect(key.format, 'SEC1');
      expect(key.encrypted, isTrue);
      expect(key.supported, isFalse);
      expect(
        () => readablePrivateKey(_ecSec1Encrypted, passphrase: _passphrase),
        throwsA(const SshFailure(SshFailureReason.privateKeyFormatUnsupported)),
      );
    });

    test('an algorithm nothing signs with is named and refused', () {
      final key = describePrivateKey(_x25519Pkcs8)!;
      expect(key.format, 'PKCS#8');
      expect(key.supported, isFalse);
    });

    test('half a pasted key answers nothing rather than throwing', () {
      for (final text in <String>[
        '-----BEGIN PRIVATE KEY-----',
        '-----BEGIN OPENSSH PRIVATE KEY----- ?? -----END OPENSSH PRIVATE KEY-----',
        'PuTTY-User-Key-File-2: ssh-rsa',
      ]) {
        expect(() => describePrivateKey(text), returnsNormally);
      }
    });
  });

  group('putting a passphrase on a key', () {
    test('what comes back is the same key, closed', () async {
      final protected = await passphraseProtectedKey(
        _ed25519Pkcs8,
        _passphrase,
      );
      final before = await _readSingle(_ed25519Pkcs8);
      final after = await _readSingle(protected, passphrase: _passphrase);

      expect(isEncryptedPrivateKey(protected), isTrue);
      expect(after.toPublicKey().encode(), before.toPublicKey().encode());
    });

    test('the wrong passphrase opens nothing', () async {
      final protected = await passphraseProtectedKey(
        _ed25519Pkcs8,
        _passphrase,
      );

      expect(
        () => _readSingle(protected, passphrase: 'not it'),
        throwsA(isA<SSHError>()),
      );
    });

    test('PKCS#1 gets the container its own shape has no room for', () async {
      final protected = await passphraseProtectedKey(_rsaPkcs1, _passphrase);
      final after = await _readSingle(protected, passphrase: _passphrase);

      expect(after.toPublicKey().encode(), base64.decode(_rsaPublicBlob));
    });

    test('an algorithm nothing here signs with is refused', () {
      expect(
        () => passphraseProtectedKey(_x25519Pkcs8, _passphrase),
        throwsA(const SshFailure(SshFailureReason.privateKeyFormatUnsupported)),
      );
    });
  });

  group('opening a key closed by a passphrase', () {
    test('what comes back needs none and is the same key', () async {
      final opened = await openedPrivateKey(closedKey, closedKeyPassphrase);

      expect(isEncryptedPrivateKey(closedKey), isTrue);
      expect(isEncryptedPrivateKey(opened), isFalse);
      expect(
        base64.encode((await _readSingle(opened)).toPublicKey().encode()),
        closedKeyPublicBlob,
      );
    });

    test('the wrong passphrase is a key that could not be read', () {
      expect(
        () => openedPrivateKey(closedKey, 'not it'),
        throwsA(const SshFailure(SshFailureReason.privateKeyUnreadable)),
      );
    });
  });
}

const String _passphrase = 'test-passphrase';

/// The public half `ssh-keygen` wrote for the RSA fixture, from its `.pub`.
const String _rsaPublicBlob =
    'AAAAB3NzaC1yc2EAAAADAQABAAABgQC85Mcnv8bnz1lARvBGwkB8jo5yAWaWAgETotcrz5s7'
    'y5XzYP9Za9pZa0zJbn89HnGvsLJJPVwuygr9VjHRyWDgJmJcMhlnbmgcwlUZU1J19puXkm6Z'
    'EyPx03T5ZYU60Oz3odMGrKunfftFqMuLJchPl5GnEHT5aEMfXSjvG3fx7AYsJFXFcj2nogaV'
    'eb5lQ366RoP8aj4r87wn7TnPrVlBXVO1PTo5tJIDUkd2wsTLROmDU7jwjs6azqhK3sHOLNlf'
    '3OjWNQgZk7vVBL63wENXm/3iglF5FXvUqFJIwC014oRzmXuG6DttkVOnE2f8DA+8793ahPqa'
    'UVTzrhjg9f/9IpRXL+H7mRaCNVwj5JwasPNXYPR1dB4V4pUwX3H3qfFQWHmyXOoQMWc+SBL6'
    '8uNOpeEoNrGRgfe5Z/mNl020k0YcCLG3bYLDgzecblOppxi499T7Ggm309UA+wdpolDC/QnE'
    'I1+TGTrHIL2JRSQcoJ/+bY04ptJ11VViq4MCc90=';

/// What `openssl pkey -pubout` says the Ed25519 fixture's public key is.
const String _ed25519PublicKey =
    '115fdeca1fdde6a9466b1f159053064b38b5cb95175908137274cff5c3b16114';

Future<SSHKeyPair> _readSingle(String secret, {String? passphrase}) async {
  final key = await readablePrivateKey(secret, passphrase: passphrase);
  return SSHKeyPair.fromPem(key.pem, key.passphrase).single;
}

void _expectConsistentRsa(RsaPrivateKey pair) {
  expect(pair.n, pair.p * pair.q, reason: 'the modulus is not p q');
  final one = BigInt.one;
  final lambda =
      (pair.p - one) * (pair.q - one) ~/ (pair.p - one).gcd(pair.q - one);
  expect(
    (pair.e * pair.d) % lambda,
    one,
    reason: 'the exponents are not inverse to each other',
  );
}

String _hex(Uint8List bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

const String _rsaPkcs8 = r'''
-----BEGIN PRIVATE KEY-----
MIIG/gIBADANBgkqhkiG9w0BAQEFAASCBugwggbkAgEAAoIBgQC85Mcnv8bnz1lA
RvBGwkB8jo5yAWaWAgETotcrz5s7y5XzYP9Za9pZa0zJbn89HnGvsLJJPVwuygr9
VjHRyWDgJmJcMhlnbmgcwlUZU1J19puXkm6ZEyPx03T5ZYU60Oz3odMGrKunfftF
qMuLJchPl5GnEHT5aEMfXSjvG3fx7AYsJFXFcj2nogaVeb5lQ366RoP8aj4r87wn
7TnPrVlBXVO1PTo5tJIDUkd2wsTLROmDU7jwjs6azqhK3sHOLNlf3OjWNQgZk7vV
BL63wENXm/3iglF5FXvUqFJIwC014oRzmXuG6DttkVOnE2f8DA+8793ahPqaUVTz
rhjg9f/9IpRXL+H7mRaCNVwj5JwasPNXYPR1dB4V4pUwX3H3qfFQWHmyXOoQMWc+
SBL68uNOpeEoNrGRgfe5Z/mNl020k0YcCLG3bYLDgzecblOppxi499T7Ggm309UA
+wdpolDC/QnEI1+TGTrHIL2JRSQcoJ/+bY04ptJ11VViq4MCc90CAwEAAQKCAYAN
gZYz42SHgq3xCKF5jb4qqc7JnAwHwdDt5IDaIxgIaIAqTM81R57vMdrltD7o0dpz
I4E792U1+0BZ6OXbCDkjDduOmA509NIA7GxFSU3mHWH2roO18kZpriL5CidCk1m+
QxXhrkr/yOREkNMs+eCewEmr1mNmyeuyvGiG4EHtTGEMmvR/D7IU4GL0ISZZ+z9+
djhNvhL/9YeIm0+857owEEpB9UTKh3zBPArcFQUZO64us7fPi4Z+TzR9Vfwpj89D
sndOLF7vxSZKb1SYZJkcsziQNTHkDPHjZnJL3r80R+HkyrT2NP3HSLjxPRl3yogi
o+jPYBh6eNhsHMcWDFxUUnRn4SxzQU4iu89u2vghL0imCLxpoCK6smguzCqjstzL
JafR/8YLND2n+oIA2743TuFIn/aY3FW4hYjHXjsHjGHUPvfFU7tp6ypCXCdxB2Oi
/D5PVcOoHeyvuOg8ohPvyF6FQWfb1AAEHjFvoyYMWUTFORlS8dLPkQqF38h6SkkC
gcEA42qJYmMsl0O7hXMw7FLYPqfJu6z66jAbR2SUpgfW+m9DhdE589/UwLUPdpAc
MJS9jPT35lFFmJyCAgBepQW6md9NPs6cev9Un1NUffwHEhZW23EDc3k1Ukq45fl0
7XfFJLuZwYDD55/q4VJ3PdDaPBBOG1BJkDSK7bC9Gf6t/YbD/l98j1fg9JM6LHIA
EYM5I1UWYG5Ov3fRwrF+omddirjNl+DZt8V1bof6HB+uc+euxmFt2rcCJm6Dq9FT
3nvDAoHBANSiuJMyDmrRCS8HgArz1lJMTw+u32UcxrFNe0voylI5/bIzrH3WsBWB
dSQOBQ3JtVU8YEG6b0RImysVrdeqppfiUqig1/+vbKj6Kuc5mbkz6hje30mgM+P7
WYxDmg5gCRjLlf1WhQ2spRsQ0MPryHEJJBFPxuiO80ACxi5g4PTQVtBelL6QnsSi
n3+WZXLWJulyKWA2OEy7dqSUDY5lo+dJdooCpzkw0M/mJR2SaR8XEIzXbbSEwCw6
PE250s933wKBwQCCrMMIr+f9e0QTaJ9iDDCJwCwhFUKQstfZ7CemR7b17F0mVZUx
VxqPKPsbq68nEzDgABs6UtTk3nmt4LyBoosYw8FFJ7+uxWzAqEdSpTEC6ac7LPNI
tQs4oAsiynavxTSY6Ntu3yiyvadfld1CvfHIta3L8BR1MlvqPLZMa5VaqseQMRoH
2/09TCQPSepUJcz9SnUzL+88AgOcFhWoCDEt9wbcEK3J9UKHIsdKxcGehDBfebiA
BszLfJFYd03z97UCgcAETV6Kq+Kayqvy5aXzksdtVtnqqVEfzJtAjx7FhGpDi6TU
bDM7QJLDfKEQH7B+fOxMUzJnYgxKR2XMU133FR7Vx+CARPDZ3YTHTnh7wTCZDLHZ
2viNls41+KnxKpT9YXgNpmDchVmf0zRr/cUbkbO2hcbTCtgtcGb/jo7P9WnXyjdX
c/JygJ6Vv+yWOkbHMgoLgyHPLompE8nsvoofrXLJhTT+ydr0T0aKTk/F72ZtGJxf
HSS9GEqDGpKJyA653+UCgcEA2yy5rbpiFzu3svJYP49FHT0pfKFRCsmdAsa0ql4E
Nkae5Lo+ThTVeLOusol1mdtAENP0r+kvlrlR8i+HSn3SyvjN+6pnlQ08KT6rf2EX
0abUHK9tOIbxT4LmXb5t+o/+FkYUFYf8gQITJTEhCgye6awzcb4o7ZmGA031eJNx
LPXACSBfcmmKC4cS5vJUFX0iGILd+YuaZ6RbPiutnuY8T+biqCKR/3rIzZ2KZiJ/
u9nUjEoThmUpHhUyt8UdVpEm
-----END PRIVATE KEY-----
''';

const String _rsaPkcs8Encrypted = r'''
-----BEGIN ENCRYPTED PRIVATE KEY-----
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
-----END ENCRYPTED PRIVATE KEY-----
''';

/// [_rsaPkcs8] as `openssl rsa -traditional` writes it.
const String _rsaPkcs1 = r'''
-----BEGIN RSA PRIVATE KEY-----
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
-----END RSA PRIVATE KEY-----
''';

const String _ecPkcs8 = r'''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgF5GDPd81g4RLEjP4
wXVdh1VthgQX9B4aGK7dsorRuBKhRANCAASk/IaefBYJax66z9pNTKmbjXqQ1kl/
3rfNin3+0qxChKBnbeU15s8nNp6ULL8K26B88pUrlCk29m5AqFU4QQXD
-----END PRIVATE KEY-----
''';

const String _ed25519Pkcs8 = r'''
-----BEGIN PRIVATE KEY-----
MC4CAQAwBQYDK2VwBCIEIApb+uv0xCQfkGG8dzHsv7eEk4vBGnvnFgxApoVWnPoL
-----END PRIVATE KEY-----
''';

const String _x25519Pkcs8 = r'''
-----BEGIN PRIVATE KEY-----
MC4CAQAwBQYDK2VuBCIEIJiiDnYJ2uckMG5Tu2ILJmtW0b4liXL5ChlwowCoTaJj
-----END PRIVATE KEY-----
''';

const String _ecSec1Encrypted = r'''
-----BEGIN EC PRIVATE KEY-----
Proc-Type: 4,ENCRYPTED
DEK-Info: AES-256-CBC,B3E2E0139FA30A42D6AD267E99E99FE8

ZVffWBPp7EQ4pbPhQgmpjhB38kAZ9l/LaU33cF4FC/Pg+XwMSRp+Q8qKxcNNz/fF
xxnUa8N7TTWmnYYAfoIYZpcKpyYRDxcJuxuwYApp4KTKRFUuaL1IHCV4qSduWz8U
rnamec8WwaQzZnb22jGJoCmilxuMefnPme16Zg/idgk=
-----END EC PRIVATE KEY-----
''';
