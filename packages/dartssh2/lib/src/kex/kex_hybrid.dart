import 'dart:typed_data';

import 'package:dartssh2/src/kex/kex_x25519.dart';
import 'package:dartssh2/src/kex/mlkem768.dart';
import 'package:dartssh2/src/kex/sntrup761.dart';
import 'package:dartssh2/src/ssh_errors.dart';
import 'package:dartssh2/src/ssh_kex.dart';
import 'package:dartssh2/src/ssh_message.dart';
import 'package:dartssh2/src/utils/compute.dart';
import 'package:dartssh2/src/utils/list.dart';
import 'package:pointycastle/export.dart';

/// The client side of `mlkem768x25519-sha256` and `sntrup761x25519-sha512`
/// as OpenSSH's `kexmlkem768x25519.c` and `kexsntrup761x25519.c` run them:
/// the public key is the KEM key followed by an X25519 key, the reply is the
/// KEM ciphertext followed by the server's X25519 key, and K is the hash of
/// the KEM secret followed by the X25519 secret.
class SSHKexHybrid implements SSHKexKEM {
  SSHKexHybrid._({
    required Uint8List kemSecretKey,
    required Uint8List kemPublicKey,
    required int ciphertextLength,
    required Uint8List Function(Uint8List, Uint8List) decapsulate,
    required Digest digest,
    required SSHKexX25519 x25519,
  })  : _kemSecretKey = kemSecretKey,
        _ciphertextLength = ciphertextLength,
        _decapsulate = decapsulate,
        _digest = digest,
        _x25519 = x25519,
        publicKey = Uint8List.fromList([...kemPublicKey, ...x25519.publicKey]);

  factory SSHKexHybrid.mlkem768x25519(Digest digest) {
    final (publicKey, secretKey) =
        MLKem768.generateKeyPair(randomBytes(32), randomBytes(32));
    return SSHKexHybrid._(
      kemSecretKey: secretKey,
      kemPublicKey: publicKey,
      ciphertextLength: MLKem768.ciphertextLength,
      decapsulate: MLKem768.decapsulate,
      digest: digest,
      x25519: SSHKexX25519(),
    );
  }

  /// The key pair is generated on another isolate: its two polynomial
  /// inversions take tens of milliseconds.
  static Future<SSHKexHybrid> sntrup761x25519Async(Digest digest) async {
    final (publicKey, secretKey) = await sshCompute(_sntrupKeyPair, null);
    return SSHKexHybrid._(
      kemSecretKey: secretKey,
      kemPublicKey: publicKey,
      ciphertextLength: Sntrup761.ciphertextLength,
      decapsulate: Sntrup761.decapsulate,
      digest: digest,
      x25519: SSHKexX25519(),
    );
  }

  final Uint8List _kemSecretKey;
  final int _ciphertextLength;
  final Uint8List Function(Uint8List, Uint8List) _decapsulate;
  final Digest _digest;
  final SSHKexX25519 _x25519;

  @override
  final Uint8List publicKey;

  @override
  Uint8List computeEncodedSecret(Uint8List serverReply) {
    if (serverReply.length != _ciphertextLength + 32) {
      throw SSHHandshakeError(
        'Invalid hybrid key exchange reply: ${serverReply.length} bytes, '
        'expected ${_ciphertextLength + 32}',
      );
    }
    final kemSecret = _decapsulate(
      _kemSecretKey,
      Uint8List.sublistView(serverReply, 0, _ciphertextLength),
    );
    final x25519Secret = _x25519.computeSharedKey(
      Uint8List.sublistView(serverReply, _ciphertextLength),
    );
    final hash = _digest.process(
      Uint8List.fromList([...kemSecret, ...x25519Secret]),
    );
    return (SSHMessageWriter()..writeString(hash)).takeBytes();
  }
}

(Uint8List, Uint8List) _sntrupKeyPair(void _) =>
    Sntrup761.generateKeyPair(randomBytes);
