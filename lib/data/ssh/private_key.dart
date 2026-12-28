/// `dartssh2` reads the OpenSSH container, PKCS#1 and SEC1. PKCS#8 and PuTTY
/// `.ppk` are converted here.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:asn1lib/asn1lib.dart';
import 'package:cryptography/cryptography.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:meta/meta.dart';
import 'package:pointycastle/export.dart' hide Padding;

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import 'putty_key.dart';
import 'ssh_wire.dart';

const AppLogger _logger = AppLogger('ssh');

/// [passphrase] is null once decrypted here, or `dartssh2` would refuse a key
/// that needs none.
typedef ReadablePrivateKey = ({String pem, String? passphrase});

/// By the PEM header, as the original tells them apart, a `.ppk` by its first
/// line.
bool isPrivateKey(String secret) =>
    isPuttyKey(secret) ||
    (secret.contains('BEGIN') && secret.contains('PRIVATE KEY'));

/// Never throws: it is asked of half-typed text, and an unsupported format is
/// reported by [readablePrivateKey].
bool isEncryptedPrivateKey(String secret) {
  if (!isPrivateKey(secret)) return false;
  if (isPuttyKey(secret)) return puttyKeyIsEncrypted(secret);
  if (_pemLabel(secret) == _encryptedPkcs8Label) return true;
  try {
    return SSHKeyPair.isEncryptedPem(secret);
  } on Object {
    return false;
  }
}

/// Slow (Argon2 over 8 MB for a version 3 `.ppk`): the caller moves it off the
/// UI isolate.
Future<ReadablePrivateKey> readablePrivateKey(
  String secret, {
  String? passphrase,
}) async {
  final trimmed = secret.trim();

  if (isPuttyKey(trimmed)) {
    return (
      pem: readPuttyKey(trimmed, passphrase: passphrase),
      passphrase: null,
    );
  }

  return switch (_pemLabel(trimmed)) {
    _pkcs8Label => (
      pem: await _readPkcs8(_pemContent(trimmed), passphrase: null),
      passphrase: null,
    ),
    _encryptedPkcs8Label => (
      pem: await _readPkcs8(_pemContent(trimmed), passphrase: passphrase),
      passphrase: null,
    ),
    // `dartssh2` does not decrypt `DEK-Info` for SEC1: a format error.
    'EC PRIVATE KEY'
        when SSHPem.decode(trimmed).headers.containsKey('DEK-Info') =>
      throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported),
    'OPENSSH PRIVATE KEY' ||
    'RSA PRIVATE KEY' ||
    'EC PRIVATE KEY' => (pem: trimmed, passphrase: passphrase),
    _ => throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported),
  };
}

/// As `openssh-key-v1`, encrypted by the library with `bcrypt_pbkdf` and
/// `aes256-ctr`. Slow like [readablePrivateKey]. Only for a key without a
/// passphrase.
Future<String> passphraseProtectedKey(String secret, String passphrase) async =>
    (await _openSshContainerOf(secret)).toPem(passphrase: passphrase);

/// A wrong passphrase is [SshFailureReason.privateKeyUnreadable]: no format
/// here tells it from a damaged key.
Future<String> openedPrivateKey(String secret, String passphrase) async =>
    (await _openSshContainerOf(secret, passphrase: passphrase)).toPem();

Future<OpenSSHKeyPair> _openSshContainerOf(
  String secret, {
  String? passphrase,
}) async {
  final key = await readablePrivateKey(secret, passphrase: passphrase);
  final List<SSHKeyPair> pairs;
  try {
    pairs = SSHKeyPair.fromPem(key.pem, key.passphrase);
  } on Object catch (error, stackTrace) {
    _logger.warning('A private key did not open', error, stackTrace);
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
  for (final pair in pairs) {
    if (_openSshPairOf(pair) case final OpenSSHKeyPair container) {
      return container;
    }
  }
  throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported);
}

/// `dartssh2` reads PKCS#1 but does not hand it back as an OpenSSH pair, so the
/// container is built from its components.
OpenSSHKeyPair? _openSshPairOf(SSHKeyPair pair) => switch (pair) {
  OpenSSHKeyPair() => pair,
  RsaPrivateKey(
    :final n,
    :final e,
    :final d,
    :final coefficient,
    :final p,
    :final q,
  ) =>
    OpenSSHRsaKeyPair(n, e, d, coefficient, p, q, ''),
  _ => null,
};

const String _pkcs8Label = 'PRIVATE KEY';
const String _encryptedPkcs8Label = 'ENCRYPTED PRIVATE KEY';

String _pemLabel(String secret) {
  final header = RegExp(r'-----BEGIN ([A-Z0-9 ]+)-----').firstMatch(secret);
  return header?.group(1) ?? '';
}

Uint8List _pemContent(String secret) {
  try {
    return SSHPem.decode(secret).content;
  } on Object {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
}

/// RSA and EC keys are already the PKCS#1 and SEC1 bodies. Ed25519 is rebuilt
/// as an OpenSSH container, whose public key has to be derived.
Future<String> _readPkcs8(Uint8List der, {String? passphrase}) async {
  final info = passphrase == null ? der : _decryptPkcs8(der, passphrase);

  final (:algorithm, :parameters, :key) = _privateKeyInfo(info);

  return switch (algorithm) {
    _rsaOid => pemDocument('RSA PRIVATE KEY', key),
    _ecOid => pemDocument('EC PRIVATE KEY', _sec1WithCurve(key, parameters)),
    _ed25519Oid => await _openSshEd25519(key),
    _ => throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported),
  };
}

const String _rsaOid = '1.2.840.113549.1.1.1';
const String _ecOid = '1.2.840.10045.2.1';
const String _ed25519Oid = '1.3.101.112';
const String _pbes2Oid = '1.2.840.113549.1.5.13';
const String _pbkdf2Oid = '1.2.840.113549.1.5.12';

typedef _PrivateKeyInfo = ({
  String algorithm,
  ASN1Object? parameters,
  Uint8List key,
});

_PrivateKeyInfo _privateKeyInfo(Uint8List der) {
  final document = _sequence(der);
  if (document.elements.length < 3) {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
  final algorithm = _asSequence(document.elements[1]);
  return (
    algorithm: _oid(algorithm.elements.first),
    parameters: algorithm.elements.length > 1 ? algorithm.elements[1] : null,
    key: _asOctets(document.elements[2]),
  );
}

/// PKCS#8 may leave the curve out of the SEC1 body, so it is put back.
Uint8List _sec1WithCurve(Uint8List body, ASN1Object? parameters) {
  if (parameters is! ASN1ObjectIdentifier) return body;
  final sequence = _sequence(body);
  if (sequence.elements.any((element) => element.tag == 0xA0)) return body;

  final curve = ASN1Object.preEncoded(0xA0, parameters.encodedBytes);
  final rebuilt = ASN1Sequence();
  rebuilt.add(sequence.elements[0]);
  rebuilt.add(sequence.elements[1]);
  rebuilt.add(curve);
  for (final element in sequence.elements.skip(2)) {
    rebuilt.add(element);
  }
  return rebuilt.encodedBytes;
}

/// The seed sits in an inner octet string: `04 20 <thirty-two bytes>`.
Future<String> _openSshEd25519(Uint8List key) async {
  final seed = _asOctets(ASN1Parser(key).nextObject());
  if (seed.length != 32) {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }

  final pair = await Ed25519().newKeyPairFromSeed(seed);
  final publicKey = Uint8List.fromList((await pair.extractPublicKey()).bytes);

  final public = SshWireWriter()
    ..writeUtf8('ssh-ed25519')
    ..writeString(publicKey);
  final private = SshWireWriter()
    ..writeUtf8('ssh-ed25519')
    ..writeString(publicKey)
    ..writeString(<int>[...seed, ...publicKey]);

  return openSshPrivateKeyPem(
    publicBlob: public.takeBytes(),
    privateBlob: private.takeBytes(),
  );
}

/// PBES2 only: the PKCS#5 v1 schemes are DES and RC2 behind MD5.
Uint8List _decryptPkcs8(Uint8List der, String passphrase) {
  final document = _sequence(der);
  if (document.elements.length < 2) {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
  final scheme = _asSequence(document.elements[0]);
  if (_oid(scheme.elements.first) != _pbes2Oid) {
    throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported);
  }

  final parameters = _asSequence(scheme.elements[1]);
  final derivation = _asSequence(parameters.elements[0]);
  if (_oid(derivation.elements.first) != _pbkdf2Oid) {
    throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported);
  }
  final encryption = _asSequence(parameters.elements[1]);
  final cipherKeyLength = _aesKeyLength(_oid(encryption.elements.first));

  final pbkdf2 = _asSequence(derivation.elements[1]);
  final salt = _asOctets(pbkdf2.elements[0]);
  final iterations = _asInteger(pbkdf2.elements[1]).toInt();
  final digest = _pbkdf2Digest(pbkdf2.elements.skip(2));

  final key = Uint8List(cipherKeyLength);
  PBKDF2KeyDerivator(HMac.withDigest(digest))
    ..init(Pbkdf2Parameters(salt, iterations, cipherKeyLength))
    ..deriveKey(Uint8List.fromList(utf8.encode(passphrase)), 0, key, 0);

  final cipher = CBCBlockCipher(AESEngine())
    ..init(
      false,
      ParametersWithIV<KeyParameter>(
        KeyParameter(key),
        _asOctets(encryption.elements[1]),
      ),
    );
  final encrypted = _asOctets(document.elements[1]);
  if (encrypted.isEmpty || encrypted.length % cipher.blockSize != 0) {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
  final plain = Uint8List(encrypted.length);
  for (var offset = 0; offset < encrypted.length; offset += cipher.blockSize) {
    cipher.processBlock(encrypted, offset, plain, offset);
  }

  // PKCS#8 has no MAC: the padding is all that catches a wrong passphrase.
  final padding = plain.last;
  if (padding < 1 || padding > cipher.blockSize || padding > plain.length) {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
  return Uint8List.sublistView(plain, 0, plain.length - padding);
}

int _aesKeyLength(String oid) => switch (oid) {
  '2.16.840.1.101.3.4.1.2' => 16,
  '2.16.840.1.101.3.4.1.22' => 24,
  '2.16.840.1.101.3.4.1.42' => 32,
  _ => throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported),
};

/// Defaults to HMAC-SHA-1, as everything written before OpenSSL 3 carries.
Digest _pbkdf2Digest(Iterable<ASN1Object> rest) {
  for (final element in rest) {
    if (element is! ASN1Sequence) continue;
    return switch (_oid(element.elements.first)) {
      '1.2.840.113549.2.7' => SHA1Digest(),
      '1.2.840.113549.2.8' => SHA224Digest(),
      '1.2.840.113549.2.9' => SHA256Digest(),
      '1.2.840.113549.2.10' => SHA384Digest(),
      '1.2.840.113549.2.11' => SHA512Digest(),
      _ => throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported),
    };
  }
  return SHA1Digest();
}

ASN1Sequence _sequence(Uint8List der) {
  try {
    return _asSequence(ASN1Parser(der).nextObject());
  } on ASN1Exception {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  } on RangeError {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
}

ASN1Sequence _asSequence(ASN1Object object) => object is ASN1Sequence
    ? object
    : throw const SshFailure(SshFailureReason.privateKeyUnreadable);

Uint8List _asOctets(ASN1Object object) => object is ASN1OctetString
    ? object.octets
    : throw const SshFailure(SshFailureReason.privateKeyUnreadable);

BigInt _asInteger(ASN1Object object) => object is ASN1Integer
    ? object.valueAsBigInteger
    : throw const SshFailure(SshFailureReason.privateKeyUnreadable);

String _oid(ASN1Object object) => object is ASN1ObjectIdentifier
    ? object.identifier ?? ''
    : throw const SshFailure(SshFailureReason.privateKeyUnreadable);

/// Read without the passphrase while the key is pasted: `.ppk` and OpenSSH
/// containers keep the public half in the clear.
@immutable
final class PrivateKeyDescription {
  const PrivateKeyDescription({
    required this.format,
    required this.supported,
    this.algorithm,
    this.encrypted = false,
  });

  /// `OpenSSH`, `PKCS#1`, `SEC1`, `PKCS#8`, `PuTTY 3`.
  final String format;

  /// Null where the file keeps it behind the passphrase: PKCS#1, SEC1, PKCS#8.
  final String? algorithm;

  final bool encrypted;

  /// False for an intact file of a kind nothing here signs with.
  final bool supported;

  String get label => algorithm == null ? format : '$algorithm · $format';
}

/// Null when it is not a private key, or is damaged beyond a format question.
/// Never throws: it is asked on every keystroke.
PrivateKeyDescription? describePrivateKey(String secret) {
  final trimmed = secret.trim();
  if (!isPrivateKey(trimmed)) return null;
  try {
    return isPuttyKey(trimmed)
        ? _describePutty(trimmed)
        : _describePem(trimmed);
  } on Object {
    return null;
  }
}

PrivateKeyDescription _describePutty(String secret) {
  final facts = readPuttyKeyFacts(secret);
  if (facts == null) {
    return const PrivateKeyDescription(format: 'PuTTY', supported: false);
  }
  final kind = _kindOf(facts.publicBlob);
  return PrivateKeyDescription(
    format: 'PuTTY ${facts.version}',
    algorithm: kind?.name,
    encrypted: facts.encrypted,
    supported: kind?.supported ?? false,
  );
}

PrivateKeyDescription? _describePem(String secret) {
  final pem = SSHPem.decode(secret);
  switch (pem.type) {
    case 'OPENSSH PRIVATE KEY':
      final container = OpenSSHKeyPairs.decode(pem.content);
      final kind = container.publicKeys.isEmpty
          ? null
          : _kindOf(container.publicKeys.first);
      return PrivateKeyDescription(
        format: 'OpenSSH',
        algorithm: kind?.name,
        encrypted: container.isEncrypted,
        supported: kind?.supported ?? false,
      );
    case 'RSA PRIVATE KEY':
      final encrypted = pem.headers.containsKey('DEK-Info');
      return PrivateKeyDescription(
        format: 'PKCS#1',
        algorithm: encrypted ? 'RSA' : 'RSA ${_rsaBits(pem.content)}',
        encrypted: encrypted,
        supported: true,
      );
    case 'EC PRIVATE KEY':
      final encrypted = pem.headers.containsKey('DEK-Info');
      return PrivateKeyDescription(
        format: 'SEC1',
        algorithm: 'ECDSA',
        encrypted: encrypted,
        supported: !encrypted,
      );
    case _pkcs8Label:
      final (:algorithm, parameters: _, :key) = _privateKeyInfo(pem.content);
      return PrivateKeyDescription(
        format: 'PKCS#8',
        algorithm: switch (algorithm) {
          _rsaOid => 'RSA ${_rsaBits(key)}',
          _ecOid => 'ECDSA',
          _ed25519Oid => 'Ed25519',
          _ => null,
        },
        supported: const <String>{
          _rsaOid,
          _ecOid,
          _ed25519Oid,
        }.contains(algorithm),
      );
    case _encryptedPkcs8Label:
      return const PrivateKeyDescription(
        format: 'PKCS#8',
        encrypted: true,
        supported: true,
      );
    default:
      return PrivateKeyDescription(format: pem.type, supported: false);
  }
}

typedef _Kind = ({String name, bool supported});

_Kind? _kindOf(Uint8List publicBlob) {
  final reader = SshWireReader(publicBlob);
  final type = reader.readUtf8();
  const String curvePrefix = 'ecdsa-sha2-';
  return switch (type) {
    'ssh-rsa' => (
      // Exponent before modulus, unlike every other encoding here.
      name: 'RSA ${(reader..readMpint()).readMpint().bitLength}',
      supported: true,
    ),
    'ssh-ed25519' => (name: 'Ed25519', supported: true),
    _ when type.startsWith(curvePrefix) => (
      name: 'ECDSA ${type.substring(curvePrefix.length)}',
      supported: true,
    ),
    'ssh-dss' => (name: 'DSA', supported: false),
    _ => (name: type, supported: false),
  };
}

int _rsaBits(Uint8List der) => _asInteger(_sequence(der).elements[1]).bitLength;
