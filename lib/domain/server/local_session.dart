import '../protocol/protocol_config.dart';
import 'server.dart';

/// Synthetic: never stored, exported, removed or renamed. The container name is
/// spelled out because the record is `const`, a test holds the two together.
const String localSessionId = 'local';

const Server localSessionServer = Server(
  id: localSessionId,
  name: '',
  hostName: '',
  defaultContainerName: 'local',
  containers: [
    ContainerConfig(
      containerName: 'local',
      protocolConfig: LocalProtocolConfig(),
    ),
  ],
);

extension LocalSession on Server {
  /// Nothing may offer to install, patch, share or forget it.
  bool get isLocalSession => id == localSessionId;
}
