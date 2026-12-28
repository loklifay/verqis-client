import 'dart:typed_data';

/// Interface for a class that implements key exchange logic.
abstract class SSHKex {}

/// Interface for a class that implements ECDH key exchange.
abstract class SSHKexECDH implements SSHKex {
  /// Public key computed from the private key.
  Uint8List get publicKey;

  BigInt computeSecret(Uint8List remotePublicKey);
}

/// Interface for a key encapsulation exchange: the client sends [publicKey]
/// and turns the server's reply into the shared secret.
abstract class SSHKexKEM implements SSHKex {
  Uint8List get publicKey;

  /// The shared secret K already encoded for the exchange hash and the key
  /// derivation, which for these exchanges is an SSH string, not an mpint.
  Uint8List computeEncodedSecret(Uint8List serverReply);
}
