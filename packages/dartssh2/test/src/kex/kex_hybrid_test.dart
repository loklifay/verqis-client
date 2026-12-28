import 'dart:typed_data';

import 'package:dartssh2/src/kex/kex_hybrid.dart';
import 'package:dartssh2/src/kex/kex_x25519.dart';
import 'package:dartssh2/src/kex/mlkem768.dart';
import 'package:dartssh2/src/kex/sntrup761.dart';
import 'package:dartssh2/src/ssh_errors.dart';
import 'package:dartssh2/src/ssh_message.dart';
import 'package:dartssh2/src/utils/list.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

/// What the server side of OpenSSH's `kex_kem_*_enc` sends back and keeps.
(Uint8List, Uint8List) _serverSide({
  required Uint8List clientPublicKey,
  required int kemPublicKeyLength,
  required (Uint8List, Uint8List) Function(Uint8List) encapsulate,
  required Digest digest,
}) {
  final kemPublicKey = Uint8List.sublistView(
    clientPublicKey,
    0,
    kemPublicKeyLength,
  );
  final clientX25519 = Uint8List.sublistView(
    clientPublicKey,
    kemPublicKeyLength,
  );
  final (kemSecret, ciphertext) = encapsulate(kemPublicKey);
  final server = SSHKexX25519();
  final hash = digest.process(Uint8List.fromList([
    ...kemSecret,
    ...server.computeSharedKey(clientX25519),
  ]));
  final reply = Uint8List.fromList([...ciphertext, ...server.publicKey]);
  return (reply, (SSHMessageWriter()..writeString(hash)).takeBytes());
}

void main() {
  test('mlkem768x25519 agrees with the server side', () {
    final client = SSHKexHybrid.mlkem768x25519(SHA256Digest());
    expect(client.publicKey, hasLength(MLKem768.publicKeyLength + 32));

    final (reply, serverSecret) = _serverSide(
      clientPublicKey: client.publicKey,
      kemPublicKeyLength: MLKem768.publicKeyLength,
      encapsulate: (pk) => MLKem768.encapsulate(pk, randomBytes(32)),
      digest: SHA256Digest(),
    );
    final secret = client.computeEncodedSecret(reply);
    expect(secret, serverSecret);
    expect(secret.sublist(0, 4), [0, 0, 0, 32]);
  });

  test('sntrup761x25519 agrees with the server side', () async {
    final client = await SSHKexHybrid.sntrup761x25519Async(SHA512Digest());
    expect(client.publicKey, hasLength(Sntrup761.publicKeyLength + 32));

    final (reply, serverSecret) = _serverSide(
      clientPublicKey: client.publicKey,
      kemPublicKeyLength: Sntrup761.publicKeyLength,
      encapsulate: (pk) => Sntrup761.encapsulate(pk, randomBytes),
      digest: SHA512Digest(),
    );
    final secret = client.computeEncodedSecret(reply);
    expect(secret, serverSecret);
    expect(secret.sublist(0, 4), [0, 0, 0, 64]);
  });

  test('rejects a reply of the wrong length', () {
    final client = SSHKexHybrid.mlkem768x25519(SHA256Digest());
    expect(
      () => client.computeEncodedSecret(Uint8List(MLKem768.ciphertextLength)),
      throwsA(isA<SSHHandshakeError>()),
    );
  });
}
