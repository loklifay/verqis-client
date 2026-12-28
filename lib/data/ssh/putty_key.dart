/// The format is defined by PuTTY's `sshpubk.c`, not an RFC. Version 1 predates
/// 0.52 and its MAC covers something else, so it is not read.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../../core/errors.dart';
import 'ssh_wire.dart';

const String _filePrefix = 'PuTTY-User-Key-File-';

const String _macKeyLabel = 'putty-private-key-file-mac-key';

/// Cut from the version 3 Argon2 tag after the cipher key and the IV.
const int _macKeyLength = 32;

/// Cheap: asked of every character typed into the credentials field.
bool isPuttyKey(String secret) => secret.trimLeft().startsWith(_filePrefix);

/// Version, key type and public half are in the clear even when the private
/// half is not.
typedef PuttyKeyFacts = ({
  int version,
  String keyType,
  bool encrypted,
  Uint8List publicBlob,
});

/// Null for anything unreadable, including version 1, which is named as a
/// format where the key is read.
PuttyKeyFacts? readPuttyKeyFacts(String secret) {
  try {
    final file = _PuttyFile.parse(secret);
    return (
      version: file.version,
      keyType: file.keyType,
      encrypted: file.cipher != _PuttyCipher.none,
      publicBlob: file.publicBlob,
    );
  } on AppFailure {
    return null;
  }
}

/// False for anything unreadable too. A broken file is reported where it is
/// read.
bool puttyKeyIsEncrypted(String secret) =>
    readPuttyKeyFacts(secret)?.encrypted ?? false;

/// An unencrypted OpenSSH private key PEM.
String readPuttyKey(String secret, {String? passphrase}) {
  final file = _PuttyFile.parse(secret);

  final keys = _deriveKeys(file, passphrase ?? '');
  final private = file.cipher == _PuttyCipher.none
      ? file.privateBlob
      : _decrypt(file.privateBlob, keys.cipherKey, keys.cipherIv);

  _verifyMac(file, private, keys.macKey);

  return openSshPrivateKeyPem(
    publicBlob: file.publicBlob,
    privateBlob: _openSshPrivateBlob(file, private),
    comment: file.comment,
  );
}

enum _PuttyCipher {
  none(wireName: 'none', blockLength: 1, keyLength: 0, ivLength: 0),
  aes256Cbc(
    wireName: 'aes256-cbc',
    blockLength: 16,
    keyLength: 32,
    ivLength: 16,
  );

  const _PuttyCipher({
    required this.wireName,
    required this.blockLength,
    required this.keyLength,
    required this.ivLength,
  });

  final String wireName;
  final int blockLength;
  final int keyLength;
  final int ivLength;
}

/// [privateBlob] is as the file carried it, still encrypted if it was.
final class _PuttyFile {
  const _PuttyFile({
    required this.version,
    required this.keyType,
    required this.cipher,
    required this.comment,
    required this.publicBlob,
    required this.privateBlob,
    required this.mac,
    required this.argon2,
  });

  final int version;
  final String keyType;
  final _PuttyCipher cipher;
  final String comment;
  final Uint8List publicBlob;
  final Uint8List privateBlob;
  final String mac;
  final _Argon2Parameters? argon2;

  static _PuttyFile parse(String secret) {
    final lines = const LineSplitter().convert(
      secret.trim().replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
    );
    if (lines.isEmpty || !lines.first.startsWith(_filePrefix)) {
      throw const SshFailure(SshFailureReason.privateKeyUnreadable);
    }

    final headers = <String, String>{};
    final blobs = <String, Uint8List>{};
    for (var index = 0; index < lines.length; index++) {
      final separator = lines[index].indexOf(':');
      if (separator < 0) continue;
      final name = lines[index].substring(0, separator);
      headers[name] = lines[index].substring(separator + 1).trim();

      if (name != 'Public-Lines' && name != 'Private-Lines') continue;
      final count = int.tryParse(headers[name] ?? '');
      if (count == null || count < 0 || index + count >= lines.length) {
        throw const SshFailure(SshFailureReason.privateKeyUnreadable);
      }
      blobs[name] = _decodeBase64(
        lines.sublist(index + 1, index + 1 + count).join(),
      );
      index += count;
    }

    final head = lines.first;
    final version =
        int.tryParse(head.substring(_filePrefix.length, head.indexOf(':'))) ??
        0;
    if (version != 2 && version != 3) {
      throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported);
    }

    final cipher = switch (headers['Encryption']) {
      'none' => _PuttyCipher.none,
      'aes256-cbc' => _PuttyCipher.aes256Cbc,
      _ => throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported),
    };

    final publicBlob = blobs['Public-Lines'];
    final privateBlob = blobs['Private-Lines'];
    final mac = headers['Private-MAC'];
    if (publicBlob == null ||
        privateBlob == null ||
        mac == null ||
        privateBlob.length % cipher.blockLength != 0) {
      throw const SshFailure(SshFailureReason.privateKeyUnreadable);
    }

    return _PuttyFile(
      version: version,
      keyType: head.substring(head.indexOf(':') + 1).trim(),
      cipher: cipher,
      comment: headers['Comment'] ?? '',
      publicBlob: publicBlob,
      privateBlob: privateBlob,
      mac: mac,
      argon2: version == 3 && cipher != _PuttyCipher.none
          ? _Argon2Parameters.from(headers)
          : null,
    );
  }
}

final class _Argon2Parameters {
  const _Argon2Parameters({
    required this.flavour,
    required this.memory,
    required this.passes,
    required this.parallelism,
    required this.salt,
  });

  final int flavour;
  final int memory;
  final int passes;
  final int parallelism;
  final Uint8List salt;

  static _Argon2Parameters from(Map<String, String> headers) {
    final flavour = switch (headers['Key-Derivation']) {
      'Argon2d' => Argon2Parameters.ARGON2_d,
      'Argon2i' => Argon2Parameters.ARGON2_i,
      'Argon2id' => Argon2Parameters.ARGON2_id,
      _ => throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported),
    };
    final memory = int.tryParse(headers['Argon2-Memory'] ?? '');
    final passes = int.tryParse(headers['Argon2-Passes'] ?? '');
    final parallelism = int.tryParse(headers['Argon2-Parallelism'] ?? '');
    final salt = headers['Argon2-Salt'];
    if (memory == null ||
        passes == null ||
        parallelism == null ||
        salt == null) {
      throw const SshFailure(SshFailureReason.privateKeyUnreadable);
    }
    return _Argon2Parameters(
      flavour: flavour,
      memory: memory,
      passes: passes,
      parallelism: parallelism,
      salt: _decodeHex(salt),
    );
  }
}

typedef _DerivedKeys = ({
  Uint8List cipherKey,
  Uint8List cipherIv,
  Uint8List macKey,
});

/// Version 3 cuts all three from one Argon2 tag. Version 2 hashes the cipher
/// and MAC keys separately and uses a zero IV. An unencrypted version 3 key is
/// MACed with an empty key.
_DerivedKeys _deriveKeys(_PuttyFile file, String passphrase) {
  final secret = Uint8List.fromList(utf8.encode(passphrase));

  if (file.version >= 3) {
    final parameters = file.argon2;
    if (parameters == null) {
      return (
        cipherKey: Uint8List(0),
        cipherIv: Uint8List(0),
        macKey: Uint8List(0),
      );
    }
    final tag = Uint8List(
      file.cipher.keyLength + file.cipher.ivLength + _macKeyLength,
    );
    Argon2BytesGenerator()
      ..init(
        Argon2Parameters(
          parameters.flavour,
          parameters.salt,
          desiredKeyLength: tag.length,
          iterations: parameters.passes,
          memory: parameters.memory,
          lanes: parameters.parallelism,
          version: Argon2Parameters.ARGON2_VERSION_13,
        ),
      )
      ..deriveKey(secret, 0, tag, 0);
    return (
      cipherKey: Uint8List.sublistView(tag, 0, file.cipher.keyLength),
      cipherIv: Uint8List.sublistView(
        tag,
        file.cipher.keyLength,
        file.cipher.keyLength + file.cipher.ivLength,
      ),
      macKey: Uint8List.sublistView(
        tag,
        file.cipher.keyLength + file.cipher.ivLength,
      ),
    );
  }

  final cipherKey = BytesBuilder();
  for (var counter = 0; cipherKey.length < file.cipher.keyLength; counter++) {
    final round = Uint8List(4)..buffer.asByteData().setUint32(0, counter);
    cipherKey.add(_sha1(<Uint8List>[round, secret]));
  }

  return (
    cipherKey: Uint8List.sublistView(
      cipherKey.takeBytes(),
      0,
      file.cipher.keyLength,
    ),
    cipherIv: Uint8List(file.cipher.ivLength),
    macKey: _sha1(<Uint8List>[
      Uint8List.fromList(ascii.encode(_macKeyLabel)),
      secret,
    ]),
  );
}

Uint8List _sha1(List<Uint8List> parts) {
  final digest = SHA1Digest();
  for (final part in parts) {
    digest.update(part, 0, part.length);
  }
  final result = Uint8List(digest.digestSize);
  digest.doFinal(result, 0);
  return result;
}

Uint8List _decrypt(Uint8List blob, Uint8List key, Uint8List iv) {
  final cipher = CBCBlockCipher(AESEngine())
    ..init(false, ParametersWithIV<KeyParameter>(KeyParameter(key), iv));
  final plain = Uint8List(blob.length);
  for (var offset = 0; offset < blob.length; offset += cipher.blockSize) {
    cipher.processBlock(blob, offset, plain, offset);
  }
  return plain;
}

/// Over the decrypted blob with its padding. A mismatch means a wrong
/// passphrase or a damaged file, and both are one failure.
void _verifyMac(_PuttyFile file, Uint8List private, Uint8List macKey) {
  final message =
      (SshWireWriter()
            ..writeUtf8(file.keyType)
            ..writeUtf8(file.cipher.wireName)
            ..writeUtf8(file.comment)
            ..writeString(file.publicBlob)
            ..writeString(private))
          .takeBytes();

  final mac = HMac.withDigest(file.version >= 3 ? SHA256Digest() : SHA1Digest())
    ..init(KeyParameter(macKey))
    ..update(message, 0, message.length);
  final result = Uint8List(mac.macSize);
  mac.doFinal(result, 0);

  final computed = result
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  if (computed != file.mac.toLowerCase()) {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
}

/// Same numbers in another order. PuTTY's little-endian Ed25519 scalar is byte
/// for byte what OpenSSH calls the seed.
Uint8List _openSshPrivateBlob(_PuttyFile file, Uint8List private) {
  final public = SshWireReader(file.publicBlob);
  final secret = SshWireReader(private);
  final writer = SshWireWriter();

  try {
    switch (file.keyType) {
      case 'ssh-rsa':
        public.readString();
        final e = public.readMpint();
        final n = public.readMpint();
        final d = secret.readMpint();
        final p = secret.readMpint();
        final q = secret.readMpint();
        final iqmp = secret.readMpint();
        writer
          ..writeUtf8('ssh-rsa')
          ..writeMpint(n)
          ..writeMpint(e)
          ..writeMpint(d)
          ..writeMpint(iqmp)
          ..writeMpint(p)
          ..writeMpint(q);
      case 'ssh-ed25519':
        public.readString();
        final publicKey = public.readString();
        final seed = secret.readString();
        writer
          ..writeUtf8('ssh-ed25519')
          ..writeString(publicKey)
          ..writeString(<int>[...seed, ...publicKey]);
      case 'ecdsa-sha2-nistp256':
      case 'ecdsa-sha2-nistp384':
      case 'ecdsa-sha2-nistp521':
        public.readString();
        final curve = public.readString();
        final point = public.readString();
        writer
          ..writeUtf8(file.keyType)
          ..writeString(curve)
          ..writeString(point)
          ..writeMpint(secret.readMpint());
      default:
        throw const SshFailure(SshFailureReason.privateKeyFormatUnsupported);
    }
  } on FormatException {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }

  return writer.takeBytes();
}

Uint8List _decodeBase64(String body) {
  try {
    return base64.decode(base64.normalize(body.replaceAll(RegExp(r'\s'), '')));
  } on FormatException {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
}

Uint8List _decodeHex(String text) {
  if (text.length.isOdd) {
    throw const SshFailure(SshFailureReason.privateKeyUnreadable);
  }
  final bytes = Uint8List(text.length ~/ 2);
  for (var index = 0; index < bytes.length; index++) {
    final byte = int.tryParse(
      text.substring(index * 2, index * 2 + 2),
      radix: 16,
    );
    if (byte == null) {
      throw const SshFailure(SshFailureReason.privateKeyUnreadable);
    }
    bytes[index] = byte;
  }
  return bytes;
}
