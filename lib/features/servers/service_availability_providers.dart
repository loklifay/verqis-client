import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../data/traffic/service_availability.dart';
import '../../domain/server/server.dart';
import 'servers_providers.dart';
import 'service_mark_providers.dart';

part 'service_availability_providers.g.dart';

/// The server is read, not watched: any write to the server list would
/// otherwise log in and ask again.
@riverpod
Future<ServiceCheck> serviceAvailability(Ref ref, String serverId) async {
  final servers = await ref.read(serversControllerProvider.future);
  final server = servers.servers.withId(serverId);
  if (server == null) {
    throw const ConfigFailure(ConfigFailureReason.missing);
  }
  final check = await checkServices(ref, server);
  // Entrances that leave by other addresses have no one answer to keep.
  if (check case ServicesAnswered(exits: [final only]) when ref.mounted) {
    await ref
        .read(serviceMarksProvider.notifier)
        .record(serverId, only.answers);
  }
  return check;
}
