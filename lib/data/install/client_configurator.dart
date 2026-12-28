import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/config_keys.dart';
import '../ssh/script_registry.dart';
import '../ssh/ssh_session.dart';
import 'wireguard_configurator.dart';
import 'xray_configurator.dart';

/// Issues one client config for an installed container, whichever protocol it
/// runs.
Future<ProtocolConfig> issueConfigForContainer({
  required SshSession session,
  required ScriptRegistry scripts,
  required DockerContainer container,
  required String hostName,
  required ProtocolConfig serverConfig,
  String primaryDns = ProtocolDefaults.primaryDns,
  String secondaryDns = ProtocolDefaults.secondaryDns,
  bool includeXdrive = false,
}) => switch (container.protocol) {
  VpnProtocol.awg || VpnProtocol.wireGuard => issueClientConfig(
    session: session,
    scripts: scripts,
    container: container,
    hostName: hostName,
    serverConfig: serverConfig,
    primaryDns: primaryDns,
    secondaryDns: secondaryDns,
  ),
  VpnProtocol.xray => issueXrayClientConfig(
    session: session,
    container: container,
    hostName: hostName,
    serverConfig: serverConfig,
    includeXdrive: includeXdrive,
  ),
  VpnProtocol.ssXray ||
  VpnProtocol.ikev2 ||
  VpnProtocol.openVpn ||
  VpnProtocol.local => throw ArgumentError.value(
    container.wireName,
    'container',
    'cannot be installed by this build',
  ),
};
