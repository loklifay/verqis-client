import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:meta/meta.dart';

@immutable
final class WireGuardKeyPair {
  const WireGuardKeyPair({required this.privateKey, required this.publicKey});

  final String privateKey;
  final String publicKey;
}

/// On the UI isolate on purpose: one pair costs less than spawning an isolate.
Future<WireGuardKeyPair> generateWireGuardKeyPair() async {
  final keyPair = await X25519().newKeyPair();
  final privateKey = await keyPair.extractPrivateKeyBytes();
  final publicKey = await keyPair.extractPublicKey();
  return WireGuardKeyPair(
    privateKey: base64.encode(privateKey),
    publicKey: base64.encode(publicKey.bytes),
  );
}

/// AmneziaWG 3.1 takes 32 random bytes, drawn as the original does.
Future<String> generateHeaderProtectionKey() async =>
    (await generateWireGuardKeyPair()).privateKey;

/// 32 bytes drawn as `wg genpsk` draws them, one per access: a key the whole
/// container shared was known to every device that held any access to it.
String generatePresharedKey() {
  final random = Random.secure();
  return base64.encode(List<int>.generate(32, (_) => random.nextInt(256)));
}
