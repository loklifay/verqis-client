import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/private_key.dart';
import 'package:verqis_client/data/ssh/putty_key.dart';
import 'package:cryptography/cryptography.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

/// The fixtures are files PuTTY wrote, from PuTTY's `cryptsuite.py` and Apache
/// MINA sshd. Converted keys are checked by their arithmetic, field by field.
void main() {
  group('version 2, in the clear', () {
    test('an RSA key converts into every field of an OpenSSH one', () {
      final pair = _single(readPuttyKey(_rsaClear));
      expect(pair, isA<OpenSSHRsaKeyPair>());
      _expectConsistentRsa(pair as OpenSSHRsaKeyPair);
      expect(pair.toPublicKey().encode(), _publicBlobOf(_rsaClear));
    });

    test(
      'an Ed25519 key keeps the seed that belongs to its public key',
      () async {
        final pair = _single(readPuttyKey(_ed25519Clear));
        expect(pair, isA<OpenSSHEd25519KeyPair>());
        await _expectConsistentEd25519(pair as OpenSSHEd25519KeyPair);
        expect(pair.toPublicKey().encode(), _publicBlobOf(_ed25519Clear));
      },
    );

    test('an ECDSA key keeps the scalar that belongs to its point', () {
      final pair = _single(readPuttyKey(_ecdsaClear));
      expect(pair, isA<OpenSSHEcdsaKeyPair>());
      _expectConsistentEcdsa(pair as OpenSSHEcdsaKeyPair);
      expect(pair.toPublicKey().encode(), _publicBlobOf(_ecdsaClear));
    });

    test('a key in the clear needs no passphrase', () {
      expect(puttyKeyIsEncrypted(_rsaClear), isFalse);
    });
  });

  group('version 2, behind aes256-cbc', () {
    test('an RSA key comes out the same as the one in the clear', () {
      final pair = _single(
        readPuttyKey(_rsaEncrypted, passphrase: _passphrase),
      ) as OpenSSHRsaKeyPair;
      _expectConsistentRsa(pair);
      expect(pair.toPublicKey().encode(), _publicBlobOf(_rsaEncrypted));
    });

    test('an Ed25519 key comes out with a seed that still matches', () async {
      final pair = _single(
        readPuttyKey(_ed25519Encrypted, passphrase: _passphrase),
      ) as OpenSSHEd25519KeyPair;
      await _expectConsistentEd25519(pair);
    });

    test('the file says a passphrase is needed before anything is decoded', () {
      expect(puttyKeyIsEncrypted(_rsaEncrypted), isTrue);
    });

    test('a wrong passphrase is a failure and not a broken key', () {
      expect(
        () => readPuttyKey(_rsaEncrypted, passphrase: 'not it'),
        throwsA(const SshFailure(SshFailureReason.privateKeyUnreadable)),
      );
    });

    test('no passphrase at all fails the same way', () {
      expect(
        () => readPuttyKey(_rsaEncrypted),
        throwsA(const SshFailure(SshFailureReason.privateKeyUnreadable)),
      );
    });
  });

  group('version 3', () {
    test('an Argon2id key converts into every field of an OpenSSH one', () {
      final pair = _single(
        readPuttyKey(_rsaArgon2id, passphrase: '123456'),
      ) as OpenSSHRsaKeyPair;
      _expectConsistentRsa(pair);
      expect(pair.toPublicKey().encode(), _publicBlobOf(_rsaArgon2id));
    });

    test('the MAC of version 3 catches a wrong passphrase', () {
      expect(
        () => readPuttyKey(_rsaArgon2id, passphrase: '123457'),
        throwsA(const SshFailure(SshFailureReason.privateKeyUnreadable)),
      );
    });
  });

  group('what is refused', () {
    test('a key type nothing here signs with is named as unsupported', () {
      expect(
        () => readPuttyKey(_dssClear),
        throwsA(const SshFailure(SshFailureReason.privateKeyFormatUnsupported)),
      );
    });

    test('version 1 is refused as a format rather than as damage', () {
      expect(
        () => readPuttyKey(_ed25519Clear.replaceFirst('File-2', 'File-1')),
        throwsA(const SshFailure(SshFailureReason.privateKeyFormatUnsupported)),
      );
    });

    test('a damaged body is refused', () {
      expect(
        () => readPuttyKey(_rsaClear.replaceFirst('AAAA', 'BBBB')),
        throwsA(const SshFailure(SshFailureReason.privateKeyUnreadable)),
      );
    });

    test(
      'asking whether a broken file is encrypted answers rather than throws',
      () {
        expect(puttyKeyIsEncrypted('PuTTY-User-Key-File-2: ssh-rsa'), isFalse);
        expect(puttyKeyIsEncrypted('not a key at all'), isFalse);
      },
    );
  });

  group('what a file says about itself before the passphrase', () {
    test('the kind and the version are read out of a key in the clear', () {
      final key = describePrivateKey(_ed25519Clear)!;
      expect(key.label, 'Ed25519 · PuTTY 2');
      expect(key.encrypted, isFalse);
      expect(key.supported, isTrue);
    });

    test('an encrypted file still names the key it carries', () {
      final key = describePrivateKey(_rsaArgon2id)!;
      expect(key.label, 'RSA 2048 · PuTTY 3');
      expect(key.encrypted, isTrue);
      expect(key.supported, isTrue);
    });

    test('the curve of an ECDSA key is part of the name', () {
      expect(
        describePrivateKey(_ecdsaClear)!.label,
        'ECDSA nistp256 · PuTTY 2',
      );
    });

    test('DSA and version 1 are named as formats rather than as damage', () {
      expect(describePrivateKey(_dssClear)!.supported, isFalse);
      expect(
        describePrivateKey(_ed25519Clear.replaceFirst('File-2', 'File-1'))!
            .supported,
        isFalse,
      );
    });
  });
}

const String _passphrase = 'super secret passphrase';

SSHKeyPair _single(String pem) => SSHKeyPair.fromPem(pem).single;

/// The public blob the file itself carries, in the SSH key wire encoding.
Uint8List _publicBlobOf(String ppk) {
  final lines = ppk.split('\n');
  final start = lines.indexWhere((line) => line.startsWith('Public-Lines:'));
  final count = int.parse(lines[start].split(':').last.trim());
  return base64.decode(lines.sublist(start + 1, start + 1 + count).join());
}

void _expectConsistentRsa(OpenSSHRsaKeyPair pair) {
  expect(pair.n, pair.p * pair.q, reason: 'the modulus is not p q');
  expect(
    pair.iqmp,
    pair.q.modInverse(pair.p),
    reason: 'the coefficient does not invert q modulo p',
  );
  final one = BigInt.one;
  final lambda =
      (pair.p - one) * (pair.q - one) ~/ (pair.p - one).gcd(pair.q - one);
  expect(
    (pair.e * pair.d) % lambda,
    one,
    reason: 'the exponents are not inverse to each other',
  );
}

Future<void> _expectConsistentEd25519(OpenSSHEd25519KeyPair pair) async {
  expect(pair.privateKey.length, 64);
  expect(
    pair.privateKey.sublist(32),
    pair.publicKey,
    reason: 'the second half of the private key is the public key',
  );
  final derived = await (await Ed25519().newKeyPairFromSeed(
    pair.privateKey.sublist(0, 32),
  )).extractPublicKey();
  expect(
    derived.bytes,
    pair.publicKey,
    reason: 'the seed does not produce the public key of the file',
  );
}

void _expectConsistentEcdsa(OpenSSHEcdsaKeyPair pair) {
  expect(pair.curveId, 'nistp256');
  final point = ECCurve_secp256r1().G * pair.d;
  expect(
    point!.getEncoded(false),
    pair.q,
    reason: 'the scalar does not produce the point of the file',
  );
}

const String _ed25519Clear = r'''
PuTTY-User-Key-File-2: ssh-ed25519
Encryption: none
Comment: ed25519-key-20170917
Public-Lines: 2
AAAAC3NzaC1lZDI1NTE5AAAAIN7fuKSIM5TbAX/1I1Ts3tfyo5eEs7JpmKsegHs/
9fIi
Private-Lines: 1
AAAAIADKJJPxsUp7JXLzm1zwk8UswW/lkiwPJ73CbqGvalgP
Private-MAC: 28a22234152feaf1d9a6a10ca0ae3a51b5e6dd52
''';

const String _ed25519Encrypted = r'''
PuTTY-User-Key-File-2: ssh-ed25519
Encryption: aes256-cbc
Comment: ed25519-key-20170917
Public-Lines: 2
AAAAC3NzaC1lZDI1NTE5AAAAIN7fuKSIM5TbAX/1I1Ts3tfyo5eEs7JpmKsegHs/
9fIi
Private-Lines: 1
0cPG5BR80jQcJmHKs6IjpHS3R4/CTnudnJB4BcjaqKlRk0l603GVMDzTxkaICCb8
Private-MAC: 381cff136b2516331ff4511cf382533fc14f0aeb
''';

const String _rsaClear = r'''
PuTTY-User-Key-File-2: ssh-rsa
Encryption: none
Comment: rsa-key-20130709
Public-Lines: 4
AAAAB3NzaC1yc2EAAAABJQAAAIBLSj7+SllQdWjkD8EN4sA/fUv/jhc+ssGmCYx3
uoiPMxjKH3xUPWu4zxJzhdlgFy4gchzjU51fDS4Oel6xGoWbGKGe4ZLQdE/t8N8l
jAfOm/5lGp5tFhHs9UHoSm/h3RsErWNjKPjTGIlID35IcOXVhfhp9fX0RU6y/ZBI
PhM20w==
Private-Lines: 8
AAAAgBx89T2fl2qNSkh0qemUEWQhkmCyTfwMSUW+bIBUawXATpGrDHLmztBOWgIy
pUb0A52S9iyAgLwugCEnYhl/qCxvoARH7ZyTdYAL4KjJDySxVuqeo/ZhLscYcMAz
MOyn8g5cR4dRgEwJ1/pRuK8r4+Z96zJG4NlxlHsUjHuj7t1dAAAAQQCTrj48XKIX
M3dxWLSsSXbUCOpmAOTviuz9LD0H1ik7a6ebr0P6GTl9z7iscBgzdjBIHMFcdvar
ophUJ5iRanCvAAAAQQCCg1VU1H5FHMipRvvw8b/zRqDsx6GTZs03ffhyKrTl1Dcd
0oKy5/U3kQwdXPOSlVZeyX8nUVE2o7DOh7INsX0dAAAAQHkPjxivrN0SQuVAx+tK
uRJ8vGL7sBOZ9gdTS25T3BVEkhRt37aDcshrodzDCzd515cwhmbLSsOsgyxcTwcX
7SA=
Private-MAC: 2416438f1a7ebdd33d519f6102d843b5f2c565d4
''';

const String _rsaEncrypted = r'''
PuTTY-User-Key-File-2: ssh-rsa
Encryption: aes256-cbc
Comment: rsa-key-20130909
Public-Lines: 4
AAAAB3NzaC1yc2EAAAABJQAAAIEAhY5eZJrX0a3+rtEZCq0nu2zvAHp16nk93jhi
p7c9tTDlGm9QEAgqzmuilEeUQ4BssxAvhCFEo/7Qbg4M7PwcA5cFkjXE4gj0YDJM
ay7l2mb5aIoS/hACgNz54p/w/UgfQC1Vygt6QtvXXAW8Lh/YCN4Zw4ViROUhoYuy
3K5SBYs=
Private-Lines: 8
mqcGPnrv9d1tYkJZSGaCy5REslPZ2xh8m7qAbN+bD1m7iQ77pLxlKyzs82rbRaC9
KSnKwsbFl7o92NT+9yYKJ7ehXyWyrUXkn9KcPk7MzNVwMuWVDXwvHodGLCyVCLYq
PNipvg2USHvnCjnnvtMysBRNJiHTMOaf/gSZLyaEuznYo3FEClMPzggY9b2nrxnV
O1ttk1FJatkRflwFjn3A/R/GpowmBnkDyCkVlTvR+uBAg8iIy1Vzj5zIV9zmzfgx
DxPot+Y81y+Xe3ohVh2s1FVvLw+KQbYbCQam5j0V/dTQ+oVWjCJBlibD3aVTGK0M
Jswz8wPwXFo5N0yX/6ZTrshbvTzoO1bg0+HUu581ZSAeqttk9C1RLmWFS8YDm0Hn
GhDXrjuAvKJ3cjeVJsumgVw45NYGARuzV24TlHUtU+eze8Y/0NsPJXoCfVoYjTjb
fjlMh9rYbRdyNHXwYTzwbw==
Private-MAC: f4c50b3da0b73c34e8989411fc48c884c09e20a0
''';

const String _ecdsaClear = r'''
PuTTY-User-Key-File-2: ecdsa-sha2-nistp256
Encryption: none
Comment: ecdsa-key-20170917
Public-Lines: 3
AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBM99zj2+E6AN
xMZ/2SKFP/fAvPfUJUdsgJyn4g7nf36vNpoaRyq1FyHLxyT34AgTl1n3DwcaBXXC
O5pCv6xFwYk=
Private-Lines: 1
AAAAIQDdmu/Dr68r6a0PNbQUN1bX+zS6J5jFsOlEAx8sR73Tuw==
Private-MAC: 012e0d61593a431ae84beb6216dd29e4b203c1c0
''';

const String _rsaArgon2id = r'''
PuTTY-User-Key-File-3: ssh-rsa
Encryption: aes256-cbc
Comment: rsa-key-20220217
Public-Lines: 6
AAAAB3NzaC1yc2EAAAADAQABAAABAQDJqngLGC4VEPxQECFimieG28bimImxJG4N
w6lZ8FHjQELXrd/yByHrVLBUecOSMtx8meozoWwyOaKwf3MgEm0bU8VHLG45kTfP
X5bbAu/V+5JAC7IDsxPB8ULPk2A7K0+whSF3v08Qrsaamw9ZH/IP1prBDyLRBaYD
539e6NkvHhmIPmpfzf7ahmRMC2+9i7f0RxG2tGtFRA5tIMLROfczU+TQImNLWZLF
dHII80TyhRXXruX1DuZGBR8s2hiazH4gY+cL/YUBvmZMLF2VYlVq/0peWqgcdEGQ
MPwlPmbpqYnN1DevLQiVU8k/ztrp3mBFigdX+P6IgYgfGkeZvvp1
Key-Derivation: Argon2id
Argon2-Memory: 8192
Argon2-Passes: 5
Argon2-Parallelism: 1
Argon2-Salt: 6fdbdf2093b7697f46686e31506c1564
Private-Lines: 14
acARqLeh0XtN0WAdOlN4G3gSDI7y8w1WvxI2ykZnh1y9J86iYo+uDpsIgdGkxNK7
swCoogl1kqYIOFe+yOsmAeynIBwyPd42KoE4er1EqKMfyiVa5Gy9wEzTawYCnK7E
aLmjUiJHU6kkRraD0QUuo1enfbu/xGqicRSVcVLYPR9jgQ5FN3+1lDHCo7bpj5up
j/ErTcFmIEmpWLBbi8gF/qU3WLi3YgiFTT6tBY3f9PlehJzcMv0DqsRqE9/F9+Oc
ZYq+/iTb95UkwfYvmKkWLqJY5Wf+it+WkGOjj5d1ti2LrBZlSd7VVaToGU5VXUzR
TG3ZzRr7yAM6PkkINzyYcGnZNz6NnYfqq4y9QD1cAzJa+00+ngavgwybKqWwV8Rm
RGn0RSBXsIDAsSwuj0rEax7VYKAfKuGJHdmK9FdJ/oEEPxQ+DmRCG368GhhWlLAY
joUl6H45qhHUNF6+a0kPK9geZZR1pbhEqeKeSTHZUbwAxkTIZPX61F9GCYNkvN5o
tVdIXXF2SgiNUdtYuKmGdNx6rOmCs2dWeH5kboQsh52gtzFpSgIEiFq/n32cG5od
mYufM7WsWlkasIXlQV8lpd2elp5ob9gOJP5P3CGzyvtLb2myEy8HPcRBHXr7qtyT
MEPTcjD5axegXLCCIk7FDTVKtl2oxTH9htGQYEaGG+3Yh7qh8lHT/aLrZkGW2tLJ
AvMHrDlWyUaBdo13yJL6ywx35wBcMDPrjU/GeHT05sShEjy7CRv3vmyEYHqJNYCC
hjFo1N2wVe18Z4pnbjDKDviZiCy1WfDkl/KidDMCD5HGo3mRZC4l3/LajrtWygmc
0rgdX1UueHVlKcakgcJX/dLoQZvFHAc6h8GhmEYMJFmJAzITholR0aMkYaToFJPe
Private-MAC: 7dcaa183900b3b60c1b90c689b2f4f283334c30d97abea1155320a4247ff42c8
''';

const String _dssClear = r'''
PuTTY-User-Key-File-2: ssh-dss
Encryption: none
Comment: dsa-key-20130709
Public-Lines: 10
AAAAB3NzaC1kc3MAAACBAMg/IxsG5BxnF5gM7IKqqR0rftxZC+n5GlbO+J4H+iIb
/KR8NBehkxG3CrBZMF96M2K1sEGYLob+3k4r71oWaPul8n5rt9kpd+JSq4iD2ygO
yg6Kd1/YDBHoxneizy6I/bGsLwhAAKWcRNrXmYVKGzhrhvZWN12AJDq2mGdj3szL
AAAAFQD7a2MltdUSF7FU3//SpW4WGjZbeQAAAIBf0nNsfKQL/TEMo7IpTrEMg5V0
RnSigCX0+yUERS42GW/ZeCZBJw7oL2XZbuBtu63vMjDgVpnb92BdrcPgjJ7EFW6D
lcyeuywStmg1ygXmDR2AQCxv0eX2CQgrdUczmRa155SDVUTvTQlO1IyKx0vwKAh1
H7E3yJUfkTAJstbGYQAAAIEAtv+cdRfNevYFkp55jVqazc8zRLvfb64jzgc5oSJV
c64kFs4yx+abYpGX9WxNxDlG6g2WiY8voDBB0YnUJsn0kVRjBKX9OceROxrfT4K4
dVbQZsdt+SLaXWL4lGJFrFZL3LZqvySvq6xfhJfakQDDivW4hUOhFPXPHrE5/Ia3
T7A=
Private-Lines: 1
AAAAFQCE6flGnmVCAbzo9YsbdJWBnxMnBA==
Private-MAC: 6ace0a5e5bf23649c1375e91dcd71d1def6c6aa1
''';
