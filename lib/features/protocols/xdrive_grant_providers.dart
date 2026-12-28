import 'dart:math';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/config/xray_settings.dart';
import '../../data/xray/google_drive_auth.dart';

part 'xdrive_grant_providers.g.dart';

const AppLogger _logger = AppLogger('xray');

/// A seam, so a test asks no Google.
@riverpod
GoogleDriveAuth googleDriveAuth(Ref ref) => const GoogleDriveAuth();

sealed class XdriveGrantState {
  const XdriveGrantState();
}

final class _XdriveGrantIdle extends XdriveGrantState {
  const _XdriveGrantIdle();
}

final class XdriveGrantAwaiting extends XdriveGrantState {
  const XdriveGrantAwaiting(this.code);

  final GoogleDeviceCode code;
}

final class XdriveGrantDone extends XdriveGrantState {
  const XdriveGrantDone(this.grant);

  final XrayXdriveGrant grant;
}

final class XdriveGrantFailed extends XdriveGrantState {
  const XdriveGrantFailed(this.failure);

  final AppFailure failure;
}

/// The device flow from the owner's client to a folder of its own. A newer
/// [start], [cancel] or the sheet going away ends the wait of an older one.
@riverpod
class XdriveGrantController extends _$XdriveGrantController {
  int _attempt = 0;

  @override
  XdriveGrantState build() {
    ref.onDispose(() => _attempt++);
    return const _XdriveGrantIdle();
  }

  /// [replacing] is the grant this one replaces. A Google one loses its folder,
  /// then is revoked. The keys of a bucket only its provider can revoke.
  Future<void> start({
    required String clientId,
    required String clientSecret,
    XrayXdriveGrant? replacing,
  }) async {
    final attempt = ++_attempt;
    final auth = ref.read(googleDriveAuthProvider);
    try {
      await _retire(auth, replacing);
      if (attempt != _attempt) return;
      final code = await auth.requestCode(clientId);
      if (attempt != _attempt) return;
      state = XdriveGrantAwaiting(code);
      final deadline = DateTime.now().add(code.expiresIn);
      var interval = code.interval;
      while (true) {
        await Future<void>.delayed(interval);
        if (attempt != _attempt) return;
        if (DateTime.now().isAfter(deadline)) {
          throw const GoogleFailure(GoogleFailureReason.expired);
        }
        final polled = await auth.poll(
          clientId: clientId,
          clientSecret: clientSecret,
          deviceCode: code.deviceCode,
        );
        if (attempt != _attempt) return;
        if (polled.refreshToken case final String refreshToken) {
          final folder = await auth.createFolder(
            clientId: clientId,
            clientSecret: clientSecret,
            refreshToken: refreshToken,
            name: _folderName(),
          );
          if (attempt != _attempt) return;
          state = XdriveGrantDone(
            XrayGoogleDriveGrant(
              clientId: clientId,
              clientSecret: clientSecret,
              refreshToken: refreshToken,
              folder: folder,
            ),
          );
          return;
        }
        switch (polled.refusal) {
          case GoogleGrantRefusal.slowDown:
            interval += const Duration(seconds: 5);
          case GoogleGrantRefusal.denied:
            throw const GoogleFailure(GoogleFailureReason.denied);
          case GoogleGrantRefusal.expired:
            throw const GoogleFailure(GoogleFailureReason.expired);
          case GoogleGrantRefusal.pending || null:
            break;
        }
      }
    } on AppFailure catch (failure) {
      if (attempt == _attempt) state = XdriveGrantFailed(failure);
    }
  }

  /// A bucket is not checked here: nothing short of a signed request would
  /// say whether the keys open it, and the core makes those.
  Future<void> connectS3({
    required String endpoint,
    required String region,
    required String bucket,
    required bool pathStyle,
    required String accessKey,
    required String secretKey,
    XrayXdriveGrant? replacing,
  }) async {
    final attempt = ++_attempt;
    try {
      await _retire(ref.read(googleDriveAuthProvider), replacing);
    } on AppFailure catch (failure) {
      if (attempt == _attempt) state = XdriveGrantFailed(failure);
      return;
    }
    if (attempt != _attempt) return;
    state = XdriveGrantDone(
      XrayS3Grant(
        endpoint: endpoint,
        region: region,
        bucket: bucket,
        pathStyle: pathStyle,
        accessKey: accessKey,
        secretKey: secretKey,
        folder: _folderName(),
      ),
    );
  }

  static Future<void> _retire(
    GoogleDriveAuth auth,
    XrayXdriveGrant? replacing,
  ) async {
    if (replacing is! XrayGoogleDriveGrant) return;
    await _dropFolder(auth, replacing);
    await auth.revoke(replacing.refreshToken);
  }

  /// A leaked grant is revoked whether or not its folder could still be
  /// reached, so a folder left behind is only logged.
  static Future<void> _dropFolder(
    GoogleDriveAuth auth,
    XrayGoogleDriveGrant grant,
  ) async {
    try {
      await auth.deleteFolder(
        clientId: grant.clientId,
        clientSecret: grant.clientSecret,
        refreshToken: grant.refreshToken,
        folder: grant.folder,
      );
    } on GoogleFailure catch (failure) {
      _logger.warning('The old XDRIVE folder stays: ${failure.reason.name}');
    }
  }

  void cancel() {
    _attempt++;
    state = const _XdriveGrantIdle();
  }

  /// Not the product's name: the folder sits in somebody's Drive.
  static String _folderName() {
    final random = Random.secure();
    return 'x-${List.generate(8, (_) => random.nextInt(36).toRadixString(36)).join()}';
  }
}
