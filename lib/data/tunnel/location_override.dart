import '../../domain/server/capitals.dart';
import '../../domain/server/server.dart';
import '../config/config_keys.dart';
import '../config/multihop_codec.dart';

/// Where the traffic comes out: a chain's exit, else the server itself. Null
/// for a server with no flag, or a flag with no capital.
GeoPoint? exitPointOf(
  Server server,
  ContainerConfig container,
  Iterable<Server> servers,
) {
  final exitId = chainExitOf(container)?.serverId;
  final exit = exitId == null
      ? server
      : servers.where((candidate) => candidate.id == exitId).firstOrNull;
  return capitals[exit?.country];
}

Map<String, Object?> locationOverrideBlock(GeoPoint point) => <String, Object?>{
  ConfigKeys.latitude: point.latitude,
  ConfigKeys.longitude: point.longitude,
};
