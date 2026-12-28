import 'package:flutter/services.dart';

import '../../core/logging/app_logger.dart';
import '../platform/channel_missing.dart';
import '../platform/pigeon/install.g.dart';

const AppLogger _logger = AppLogger('install');

/// Keeps the process alive while an installation runs. Only Android kills a
/// process from under a running socket.
abstract interface class InstallForeground {
  /// Starts the hold, or moves it on to [step] of [steps].
  Future<void> show({
    required String title,
    required String text,
    required int step,
    required int steps,
  });

  /// Lets the process go but leaves the notice behind.
  Future<void> failed({required String title, required String text});

  Future<void> stop();
}

final class NoInstallForeground implements InstallForeground {
  const NoInstallForeground();

  @override
  Future<void> show({
    required String title,
    required String text,
    required int step,
    required int steps,
  }) async {}

  @override
  Future<void> failed({required String title, required String text}) async {}

  @override
  Future<void> stop() async {}
}

final class AndroidInstallForeground implements InstallForeground {
  AndroidInstallForeground([InstallHostApi? api])
    : _api = api ?? InstallHostApi();

  final InstallHostApi _api;

  @override
  Future<void> show({
    required String title,
    required String text,
    required int step,
    required int steps,
  }) => _call('show', () => _api.show(title, text, step, steps));

  @override
  Future<void> failed({required String title, required String text}) =>
      _call('failed', () => _api.failed(title, text));

  @override
  Future<void> stop() => _call('stop', _api.stop);

  Future<void> _call(String method, Future<void> Function() call) async {
    try {
      await call();
    } on PlatformException catch (error, stackTrace) {
      if (isChannelMissing(error)) {
        _logger.warning('No install service on this host', error, stackTrace);
        return;
      }
      _logger.warning('The install service refused $method', error, stackTrace);
    }
  }
}

/// Built where the language is known, so nothing below the widgets localizes.
final class InstallNotice {
  const InstallNotice({
    required this.title,
    required this.running,
    required this.failed,
  });

  /// Never the server address: the notification shows on the lock screen.
  final String title;

  final String running;
  final String failed;
}
