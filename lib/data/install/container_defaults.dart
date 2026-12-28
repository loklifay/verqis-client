import 'dart:math';

import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/awg_generator.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/xray_settings.dart';

/// The server half of a container about to be installed: `createBaseConfig`
/// plus `generateAwgParameters` of the original.
Future<Map<String, Object?>> newContainerParameters(
  DockerContainer container, {
  String? port,
  Random? random,
}) async => switch (container.protocol) {
  VpnProtocol.awg => await _awgServer(port ?? ProtocolDefaults.awgPort, random),
  VpnProtocol.wireGuard => _wireGuardServer(
    port ?? ProtocolDefaults.wireGuardPort,
  ),
  VpnProtocol.xray => _xrayServer(port ?? XrayDefaults.port, random),
  VpnProtocol.ssXray ||
  VpnProtocol.ikev2 ||
  VpnProtocol.openVpn ||
  VpnProtocol.local => throw ArgumentError.value(
    container.wireName,
    'container',
    'cannot be installed by this build',
  ),
};

ProtocolConfig containerConfigOf(
  DockerContainer container,
  Map<String, Object?> server,
) => switch (container.protocol) {
  VpnProtocol.awg => AwgProtocolConfig(server: server, client: const {}),
  VpnProtocol.xray || VpnProtocol.ssXray => XrayProtocolConfig(
    server: server,
    client: const {},
    protocolName: container.protocol.wireName,
  ),
  _ => WireGuardProtocolConfig(server: server, client: const {}),
};

Future<ProtocolConfig> newContainerConfig(
  DockerContainer container, {
  String? port,
  Random? random,
}) async => containerConfigOf(
  container,
  await newContainerParameters(container, port: port, random: random),
);

Map<String, Object?> _wireGuardServer(String port) => {
  ConfigKeys.port: port,
  ConfigKeys.transportProto: 'udp',
  ConfigKeys.subnetAddress: ProtocolDefaults.subnetAddress,
  ConfigKeys.subnetCidr: ProtocolDefaults.subnetCidr,
};

Future<Map<String, Object?>> _awgServer(String port, Random? random) async => {
  ..._wireGuardServer(port),
  ConfigKeys.protocolVersion: ProtocolDefaults.awgProtocolVersion,
  ...await generateAwgObfuscation(const AwgGenerationRequest(), random: random),
};

/// Only the keys that describe this container: the rest falls back through
/// [xraySetting], otherwise stored defaults would freeze at install time.
Map<String, Object?> _xrayServer(String port, Random? random) => {
  ConfigKeys.port: port,
  ConfigKeys.transportProto: 'tcp',
  XraySettingKeys.site:
      XrayDefaults.installSites[(random ?? Random.secure()).nextInt(
        XrayDefaults.installSites.length,
      )],
  XraySettingKeys.security: XrayDefaults.security,
  XraySettingKeys.flow: XrayDefaults.flow,
  XraySettingKeys.transport: XrayDefaults.transport,
  XraySettingKeys.fingerprint: XrayDefaults.fingerprint,
};

/// Whether the edit needs a new container: the port is published by
/// `docker run`, and changing it breaks every access issued for the old one.
bool reinstallRequired(
  Map<String, Object?> stored,
  Map<String, Object?> edited,
) => readString(stored, ConfigKeys.port) != readString(edited, ConfigKeys.port);
