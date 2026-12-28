import '../../domain/protocol/vpn_protocol.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/xray_routing.dart';
import 'dpi_strategy_codec.dart';

/// What in a session config takes sites past the DPI, whatever the settings
/// have moved on to. The desktop component reports on itself.
enum SessionDpi {
  none,

  /// The Android router, for rules, services or the names it finds.
  router,

  /// The XRay core, which writes the outbound only where a rule leads to it.
  core,
}

SessionDpi sessionDpiOf(Map<String, Object?> config) {
  if (config.containsKey(DpiKeys.bypass) ||
      config.containsKey(DpiKeys.strategies) ||
      config.containsKey(DpiKeys.climb) ||
      config[DpiKeys.telegramRelay] == true) {
    return SessionDpi.router;
  }
  final protocol = VpnProtocol.fromWireName(
    readString(config, ConfigKeys.protocol) ?? '',
  );
  if (protocol == null || !protocol.runsOnXray) return SessionDpi.none;
  final data = readObject(config, protocol.configDataKey);
  final document = decodeJsonObject(readString(data, ConfigKeys.config) ?? '');
  final outbounds = document == null
      ? const <Map<String, Object?>>[]
      : readObjectList(document, XrayKeys.outbounds);
  return outbounds.any(
        (outbound) => readString(outbound, 'tag') == XrayTags.directDpi,
      )
      ? SessionDpi.core
      : SessionDpi.none;
}
