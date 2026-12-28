import 'dart:async';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import 'system_channel.dart';

const AppLogger _logger = AppLogger('platform');

/// Counted, so the screen dims only when the last code on it is gone.
final class BrightScreen {
  BrightScreen(this._channel);

  final SystemChannel _channel;

  int _holds = 0;

  /// The returned release may be called more than once.
  void Function() hold() {
    if (_holds++ == 0) unawaited(_apply(enabled: true));
    var released = false;
    return () {
      if (released) return;
      released = true;
      if (--_holds == 0) unawaited(_apply(enabled: false));
    };
  }

  Future<void> _apply({required bool enabled}) async {
    try {
      await _channel.setBrightScreen(enabled: enabled);
    } on PlatformFailure catch (error, stackTrace) {
      _logger.warning('The screen brightness was not set', error, stackTrace);
    }
  }
}
