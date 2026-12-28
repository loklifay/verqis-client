import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/traffic/tunnel_exit.dart';
import '../../domain/server/local_session.dart';
import '../servers/servers_providers.dart';
import 'connection_providers.dart';

export '../../data/traffic/tunnel_exit.dart' show TunnelExit;

part 'tunnel_exit_providers.g.dart';

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not dial a server.
@Riverpod(keepAlive: true)
ExitProbe? exitProbe(Ref ref) => null;

/// Asked of the server once a session. Null with no tunnel, no answer yet, a
/// session without a server, or the proxy mode.
@Riverpod(keepAlive: true)
Future<TunnelExit?> tunnelExit(Ref ref) async {
  final probe = ref.watch(exitProbeProvider);
  if (probe == null) return null;
  if (!ref.watch(sessionSettledProvider)) return null;
  if (ref.watch(proxySessionControllerProvider).running) return null;

  await Future<void>.delayed(namesSettleDelay);
  if (!ref.read(sessionSettledProvider)) return null;
  final server = ref.read(activeServerProvider);
  if (server == null || server.isLocalSession) return null;
  return probe(server);
}
