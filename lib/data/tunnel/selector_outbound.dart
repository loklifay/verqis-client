import '../../domain/connection/connection_variant.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/xray_balancer.dart';
import '../config/xray_outbound_migration.dart';

/// The entrance a selector leads to [server] by. Null for a server that is not
/// XRay.
ConnectionVariant? selectorEntranceOf(Server server) =>
    switch (server.defaultContainer) {
      final container? when container.protocolConfig is XrayProtocolConfig =>
        ConnectionVariant(
          serverId: server.id,
          containerName: container.containerName,
        ),
      _ => null,
    };

/// The outbound of [selectorEntranceOf]. Null for a server no selector can lead
/// to: one that is not XRay, balances by itself or dials through another
/// outbound.
Map<String, Object?>? selectorOutboundOf(Server? server) {
  final config = server?.defaultContainer?.protocolConfig;
  if (config is! XrayProtocolConfig) return null;
  final document = xrayDocumentOf(config);
  if (document == null || xrayBalancerTagOf(document) != null) return null;
  final outbound = xrayServerOutbound(withCurrentOutbounds(document));
  if (outbound == null) return null;
  final sockopt = readObject(readObject(outbound, 'streamSettings'), 'sockopt');
  return readObject(outbound, 'proxySettings').isNotEmpty ||
          readString(sockopt, 'dialerProxy') != null
      ? null
      : outbound;
}

Map<String, Object?>? xrayDocumentOf(XrayProtocolConfig config) {
  final native = config.clientConfig?.nativeConfig;
  if (native == null) return null;

  final decoded = decodeJsonObject(native);
  if (decoded == null) return null;
  return readObjectList(decoded, XrayKeys.outbounds).isEmpty ? null : decoded;
}
