import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/config/config_keys.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import 'session_list_push.dart';

part 'server_circle_push.g.dart';

const AppLogger _logger = AppLogger('circle');

/// The circle of servers a live session should hold, as the config carries
/// it. Null without a session, so nothing is built for one nobody raised.
@Riverpod(keepAlive: true)
String? liveServerCircle(Ref ref) =>
    watchSessionList(ref, ConfigKeys.serverCircle);

/// Hands the session the circle wherever it differs from what the session
/// holds: a server added, removed or moved, or the part switched.
@Riverpod(keepAlive: true)
void serverCirclePush(Ref ref) =>
    SessionListPush(
      ref,
      ConfigKeys.serverCircle,
      wanted: liveServerCircleProvider,
      send: (entries) => _send(ref, entries),
    ).follow(
      onSilent: () =>
          _logger.debug('No session status to hand the circle after'),
    );

Future<bool> _send(Ref ref, List<Object?> entries) async {
  try {
    final taken = await ref
        .read(tunnelChannelProvider)
        .setServerCircle(entries);
    if (!taken) _logger.info('No session took the circle of servers');
    return taken;
  } on AppFailure catch (failure) {
    _logger.failure('The session kept its circle of servers', failure);
    return false;
  }
}
