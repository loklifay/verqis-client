import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../../domain/update/release_version.dart';
import '../../domain/update/retraction.dart';
import '../../domain/update/update_release.dart';
import '../config/json_read.dart';

/// The service's ceiling: even a signed manifest's download is network bytes.
const int _maxUpdateAssetSize = 512 * 1024 * 1024;

/// [signature] is base64 Ed25519 over the exact bytes by one of [publicKeys].
/// Null for anything this build cannot trust.
Future<UpdateRelease?> verifiedRelease({
  required String manifest,
  required String signature,
  required List<List<int>> publicKeys,
}) async {
  final List<int> signed;
  try {
    signed = base64.decode(signature.trim());
  } on FormatException {
    return null;
  }
  final bytes = utf8.encode(manifest);
  var holds = false;
  for (final publicKey in publicKeys) {
    if (publicKey.length != 32) continue;
    holds = await Ed25519().verify(
      bytes,
      signature: Signature(
        signed,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );
    if (holds) break;
  }
  if (!holds) return null;

  final decoded = decodeJsonObject(manifest);
  if (decoded == null) return null;
  final version = ReleaseVersion.parse(readString(decoded, 'version') ?? '');
  if (version == null) return null;
  final signedAt = DateTime.tryParse(readString(decoded, 'signed') ?? '');
  if (signedAt == null) return null;

  final assets = <String, UpdateAsset>{};
  for (final MapEntry(:key, :value) in readObject(decoded, 'assets').entries) {
    if (value is! Map<String, Object?>) continue;
    if (_assetOf(value) case final UpdateAsset asset) assets[key] = asset;
  }
  return UpdateRelease(
    version: version,
    signed: signedAt.toUtc(),
    assets: assets,
    manifest: manifest,
    signature: signature,
    retracted: {
      for (final entry in readObjectList(decoded, 'retracted'))
        ?ReleaseVersion.parse(readString(entry, 'version') ?? ''):
            RetractionReason.parse(readString(entry, 'reason') ?? ''),
    },
  );
}

/// The service's refusals: HTTPS only, a real digest, a bounded size, and a
/// name that is not a path.
UpdateAsset? _assetOf(Map<String, Object?> json) {
  final name = readString(json, 'name') ?? '';
  final url = Uri.tryParse(readString(json, 'url') ?? '');
  final sha256 = (readString(json, 'sha256') ?? '').toLowerCase();
  final size = readInt(json, 'size') ?? 0;
  if (url == null || url.scheme != 'https' || url.host.isEmpty) return null;
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) return null;
  if (size <= 0 || size > _maxUpdateAssetSize) return null;
  if (name.isEmpty || name.contains(RegExp(r'[/\\:]'))) return null;
  return UpdateAsset(name: name, url: url, sha256: sha256, size: size);
}
