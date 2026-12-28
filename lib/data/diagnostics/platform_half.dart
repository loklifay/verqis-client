import '../../core/logging/app_logger.dart';
import '../tunnel/platform_logs.dart';
import '../tunnel/tunnel_channel.dart';
import 'platform_diagnostics.dart';

const AppLogger _logger = AppLogger('diagnostics');

/// What the native side tells a snapshot, its log only with [logging] on.
/// Either half that does not answer leaves the other: the platform then stays
/// empty and the log null.
Future<({PlatformDiagnostics platform, PlatformLogs? logs})> readPlatformHalf(
  TunnelChannel channel, {
  required bool logging,
}) async {
  var platform = PlatformDiagnostics.none;
  try {
    platform = await channel.diagnostics();
  } on Object catch (error, stackTrace) {
    _logger.warning('The platform half was not collected', error, stackTrace);
  }
  PlatformLogs? logs = PlatformLogs.none;
  if (logging) {
    try {
      logs = await channel.logs();
    } on Object catch (error, stackTrace) {
      logs = null;
      _logger.warning('The platform log was not read', error, stackTrace);
    }
  }
  return (platform: platform, logs: logs);
}
