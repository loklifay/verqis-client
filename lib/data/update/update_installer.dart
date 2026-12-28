import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../domain/update/update_release.dart';
import '../desktop/service_client.dart';
import '../desktop/service_protocol.dart';
import '../platform/pigeon/update.g.dart';
import 'update_download.dart';
import '../../core/file_paths.dart';

const AppLogger _logger = AppLogger('update');

abstract interface class UpdateInstaller {
  /// Null while it cannot tell yet, [learned] says when to ask again.
  bool? offers(UpdateRelease release);

  Stream<void> get learned;

  /// Success means the installer has it: on Windows this process is about to
  /// be replaced, on Android the system took the package.
  Future<Result<void>> install(
    UpdateRelease release, {
    required UpdateProgress onProgress,
  });

  /// The release it installed is the one running, so what it kept for a retry
  /// can go.
  Future<void> arrived();
}

/// Hands the service only the signed manifest: a SYSTEM process must not run a
/// file named by whoever can open the pipe.
final class WindowsUpdateInstaller implements UpdateInstaller {
  WindowsUpdateInstaller(this._client);

  final ServiceClient _client;

  /// Only the service's own architecture: an x64 window runs emulated beside
  /// an ARM64 service, and the service installs none other.
  @override
  bool? offers(UpdateRelease release) =>
      _client.answered ? release.assets.containsKey(_client.platform) : null;

  @override
  Stream<void> get learned =>
      _client.statuses.where((status) => status == ServiceStatus.ready);

  @override
  Future<Result<void>> install(
    UpdateRelease release, {
    required UpdateProgress onProgress,
  }) async {
    try {
      await _client.callAside(
        ServiceProtocol.methodUpdateInstall,
        <String, Object?>{
          'manifest': release.manifest,
          'signature': release.signature,
        },
        deadline: const Duration(minutes: 16),
      );
      return const Result.success(null);
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    }
  }

  @override
  Future<void> arrived() async {}
}

final class AndroidUpdateInstaller implements UpdateInstaller {
  AndroidUpdateInstaller({UpdateHostApi? api}) : _api = api ?? UpdateHostApi();

  final UpdateHostApi _api;

  /// The only split the system installs over this one.
  static String? get _platform => switch (Abi.current()) {
    Abi.androidArm64 => 'android-arm64-v8a',
    Abi.androidArm => 'android-armeabi-v7a',
    _ => null,
  };

  @override
  bool offers(UpdateRelease release) => release.assets.containsKey(_platform);

  @override
  Stream<void> get learned => const Stream<void>.empty();

  @override
  Future<Result<void>> install(
    UpdateRelease release, {
    required UpdateProgress onProgress,
  }) async {
    final asset = release.assets[_platform];
    if (asset == null) {
      return const Result.failure(UpdateFailure(UpdateFailureReason.noAsset));
    }
    try {
      if (!await _api.canInstall()) {
        await _api.openInstallSettings();
        return const Result.failure(
          UpdateFailure(UpdateFailureReason.notPermitted),
        );
      }
      final cache = await getApplicationCacheDirectory();
      final downloaded = await downloadUpdateAsset(
        asset,
        Directory(pathIn(cache.path, 'update')),
        onProgress: onProgress,
      );
      final File file;
      switch (downloaded) {
        case Failure(:final failure):
          return Result.failure(failure);
        case Success(:final value):
          file = value;
      }
      final outcome = await _api.install(file.path);
      return switch (outcome) {
        'installed' => const Result.success(null),
        'cancelled' => const Result.failure(
          UpdateFailure(UpdateFailureReason.cancelled),
        ),
        _ => const Result.failure(
          UpdateFailure(UpdateFailureReason.installRefused),
        ),
      };
    } on PlatformException catch (error) {
      _logger.warning('The system installer refused: ${error.code}');
      return const Result.failure(
        UpdateFailure(UpdateFailureReason.installRefused),
      );
    }
  }

  @override
  Future<void> arrived() async {
    try {
      final downloads = Directory(
        pathIn((await getApplicationCacheDirectory()).path, 'update'),
      );
      if (await downloads.exists()) await downloads.delete(recursive: true);
    } on FileSystemException catch (error) {
      _logger.warning('The installed release stayed behind: $error');
    }
  }
}
