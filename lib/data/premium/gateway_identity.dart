import 'dart:math';

import 'package:pointycastle/export.dart';

import 'gateway_envelope.dart';

const String _builtKey = String.fromEnvironment('VERQIS_AGW_PUBLIC_KEY');
const String _builtStorages = String.fromEnvironment('VERQIS_AGW_STORAGES');

/// The Amnezia Gateway's public key and the storages of its mirror lists.
/// They come with the build (`--dart-define-from-file`), not the sources,
/// as Amnezia keeps them out of its own.
final class GatewayIdentity {
  GatewayIdentity({required this.publicKeyPem, this.storages = const []});

  /// The PEM exactly as the official app carries it: the mirror lists open
  /// under a digest of this text.
  final String publicKeyPem;

  /// In the order the official app tries them.
  final List<String> storages;

  late final RSAPublicKey publicKey = readRsaPublicKey(publicKeyPem);

  /// Null in a build given none, which offers no Premium.
  static final GatewayIdentity? built = _builtKey != ''
      ? GatewayIdentity(
          publicKeyPem: _pem(_builtKey),
          storages: [
            for (final storage in _builtStorages.split(','))
              if (storage.trim().isNotEmpty) storage.trim(),
          ],
        )
      : null;
}

/// The build carries the key's Base64 on one line, as a define cannot hold a
/// line break on every host. The PEM is laid out as the official app's is.
String _pem(String body) => [
  '-----BEGIN PUBLIC KEY-----',
  for (var start = 0; start < body.length; start += 64)
    body.substring(start, min(start + 64, body.length)),
  '-----END PUBLIC KEY-----',
].join('\n');
