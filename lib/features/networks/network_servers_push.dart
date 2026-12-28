import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/config/config_keys.dart';
import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/geo/geo_service_tables.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../home/session_list_push.dart';
import '../servers/provider_geo_tables_providers.dart';

part 'network_servers_push.g.dart';

const AppLogger _logger = AppLogger('networks');

/// The servers of networks a live session should hold, as the config carries
/// them. Null without a session, so nothing is built for one nobody raised.
@Riverpod(keepAlive: true)
String? liveNetworkServers(Ref ref) =>
    watchSessionList(ref, ConfigKeys.networkServers);

/// Hands the session the rules wherever they differ from what it holds. A list
/// held back for its files is retried when a table arrives too.
@Riverpod(keepAlive: true)
void networkServersPush(Ref ref) {
  final push = SessionListPush(
    ref,
    ConfigKeys.networkServers,
    wanted: liveNetworkServersProvider,
    prepare: (listed) => _handFiles(ref, listed),
    send: (entries) => _send(ref, entries),
  );
  push.follow(
    onSilent: () => _logger.debug(
      'No session status to hand the servers of networks after',
    ),
  );
  ref.listen(providerGeoTablesControllerProvider, (_, _) {
    unawaited(push.deliver());
  });
  ref.listen(desktopServiceStatusProvider, (_, next) {
    if (next.value == ServiceStatus.ready) unawaited(push.deliver());
  });
}

/// The tables and lists the servers name go first, or a move to one of them
/// would find its file missing.
Future<bool> _handFiles(Ref ref, String listed) async {
  try {
    await ref
        .read(providerGeoTablesControllerProvider.notifier)
        .handOverFiles(sessionFilesNamedIn(listed));
    return true;
  } on AppFailure catch (failure) {
    _logger.failure('The servers of networks wait for their files', failure);
    return false;
  }
}

Future<bool> _send(Ref ref, List<Object?> entries) async {
  try {
    final taken = await ref
        .read(tunnelChannelProvider)
        .setNetworkServers(entries);
    if (!taken) _logger.info('No session took the servers of networks');
    return taken;
  } on AppFailure catch (failure) {
    _logger.failure('The session kept its servers of networks', failure);
    return false;
  }
}
