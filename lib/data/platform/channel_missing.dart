import 'package:flutter/services.dart';

import '../../core/logging/app_logger.dart';

/// Pigeon reports a missing host as `channel-error`, not
/// [MissingPluginException].
bool isChannelMissing(PlatformException error) => error.code == 'channel-error';

/// Logs a missing or refusing channel under [what] and answers null.
Future<T?> invokeOrNull<T>(
  MethodChannel channel,
  String method,
  AppLogger logger,
  String what, [
  Map<String, Object?>? arguments,
]) async {
  try {
    return await channel.invokeMethod<T>(method, arguments);
  } on MissingPluginException catch (error, stackTrace) {
    logger.warning('No $what plugin behind $method', error, stackTrace);
  } on PlatformException catch (error, stackTrace) {
    logger.warning('The $what refused $method', error, stackTrace);
  }
  return null;
}
