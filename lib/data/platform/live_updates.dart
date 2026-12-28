import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/logging/app_logger.dart';
import 'pigeon/tunnel.g.dart';

const AppLogger _logger = AppLogger('system');

/// Null where it cannot be told: no Android, or no answer.
Future<bool?> liveUpdatesSupported() async {
  if (!Platform.isAndroid) return null;
  try {
    return await TunnelHostApi().liveUpdatesSupported();
  } on PlatformException catch (error, stackTrace) {
    _logger.warning('The Live Update support did not come', error, stackTrace);
    return null;
  }
}
