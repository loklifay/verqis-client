import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/config_keys.dart';
import '../ssh/script_registry.dart';
import '../ssh/ssh_session.dart';
import 'client_configurator.dart';
import 'clients_table.dart';

typedef IssuedClient = ({ProtocolConfig config, String? clientId});

/// Issues one access and records it in the table of accesses, otherwise the
/// peer is one the list can only guess at. [userData] goes into the row as is.
Future<IssuedClient> issueAndRegisterClient({
  required SshSession session,
  required DockerContainer container,
  required String hostName,
  required ProtocolConfig serverConfig,
  required String name,
  required DateTime now,
  ScriptRegistry scripts = const ScriptRegistry(),
  String? deviceName,
  DateTime? expiresAt,
  Map<String, Object?> userData = const {},
  String primaryDns = ProtocolDefaults.primaryDns,
  String secondaryDns = ProtocolDefaults.secondaryDns,
  bool includeXdrive = false,
}) async {
  final config = await issueConfigForContainer(
    session: session,
    scripts: scripts,
    container: container,
    hostName: hostName,
    serverConfig: serverConfig,
    primaryDns: primaryDns,
    secondaryDns: secondaryDns,
    includeXdrive: includeXdrive,
  );

  final clientId = clientIdOf(config);
  if (clientId != null) {
    await appendClient(
      session: session,
      container: container,
      clientId: clientId,
      name: name,
      deviceName: deviceName,
      expiresAt: expiresAt,
      userData: userData,
      now: now,
    );
  }
  return (config: config, clientId: clientId);
}
