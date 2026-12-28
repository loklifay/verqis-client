import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/logging/app_logger.dart';
import 'pigeon/tunnel.g.dart';
import 'system_name.dart';

const AppLogger _logger = AppLogger('system');

/// Null where it cannot be told. Android's comes over the channel, so it lives
/// apart from `system_name.dart`, which the console binary reads.
Future<String?> systemRelease() async {
  if (!Platform.isAndroid) {
    return systemReleaseOf(
      Platform.operatingSystem,
      Platform.operatingSystemVersion,
    );
  }
  try {
    return await TunnelHostApi().systemRelease();
  } on PlatformException catch (error, stackTrace) {
    _logger.warning('The system release did not come', error, stackTrace);
    return null;
  }
}
