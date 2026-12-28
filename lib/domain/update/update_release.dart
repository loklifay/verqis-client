import 'package:meta/meta.dart';

import 'release_version.dart';
import 'retraction.dart';

@immutable
final class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.url,
    required this.sha256,
    required this.size,
  });

  final String name;
  final Uri url;

  /// Lowercase hex.
  final String sha256;
  final int size;
}

/// [manifest] and [signature] travel as they arrived: the Windows service
/// verifies the same bytes before installing.
@immutable
final class UpdateRelease {
  const UpdateRelease({
    required this.version,
    required this.signed,
    required this.assets,
    required this.manifest,
    required this.signature,
    this.retracted = const {},
  });

  final ReleaseVersion version;

  /// When the manifest was signed: one signed before a manifest already seen
  /// is an old release passed off as the latest.
  final DateTime signed;

  /// By platform: `android-arm64-v8a`, `android-armeabi-v7a`, `windows-x64`,
  /// `windows-arm64`.
  final Map<String, UpdateAsset> assets;

  final String manifest;
  final String signature;

  /// Earlier releases withdrawn since, and why.
  final Map<ReleaseVersion, RetractionReason> retracted;
}
