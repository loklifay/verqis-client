import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/install/iptables_rules.dart';
import '../../data/ssh/server_session.dart';
import '../../domain/server/server.dart';
import 'servers_providers.dart';

part 'outbound_address_providers.g.dart';

/// Read over SSH, since the hoster adds and removes them.
@riverpod
Future<List<String>> serverAddresses(Ref ref, String serverId) async {
  final server = ref
      .watch(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId);
  if (server == null) return const [];
  return withServerSession(ref, server, hostAddresses);
}
