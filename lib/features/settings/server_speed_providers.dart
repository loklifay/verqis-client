import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/config/config_keys.dart';
import '../../data/diagnostics/server_speed.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../home/connection_providers.dart';
import '../home/tunnel_silence_providers.dart';
import '../servers/servers_providers.dart';

part 'server_speed_providers.g.dart';

/// Wired at the composition root only: a widget test must not dial a server.
@Riverpod(keepAlive: true)
ServerSpeedSources? serverSpeedSources(Ref ref) => null;

@Riverpod(keepAlive: true)
class ServerSpeedController extends _$ServerSpeedController {
  @override
  ServerSpeedRun? build() => null;

  Future<void> run() async {
    if (state?.running ?? false) return;
    final startedAt = DateTime.now();
    void settle(ServerSpeed result) =>
        state = ServerSpeedRun(startedAt: startedAt, result: result);

    final refusal = _refusal();
    final live = _liveContainer();
    final sources = ref.read(serverSpeedSourcesProvider);
    if (refusal != null || live == null || sources == null) {
      settle(ServerSpeed.refused(refusal ?? ServerSpeedRefusal.notOwnServer));
      return;
    }

    state = ServerSpeedRun(
      startedAt: startedAt,
      phase: ServerSpeedPhase.preparing,
    );
    settle(
      await measureServerSpeed(
        server: live.server,
        container: live.container,
        sources: sources,
        onPhase: (phase) =>
            state = ServerSpeedRun(startedAt: startedAt, phase: phase),
        sessionChanged: () {
          final now = _liveContainer();
          return _refusal() != null ||
              now?.server.id != live.server.id ||
              now?.container != live.container;
        },
      ),
    );
  }

  ServerSpeedRefusal? _refusal() {
    if (ref.read(connectionStateControllerProvider) !=
        ConnectionStatus.connected) {
      return ServerSpeedRefusal.noSession;
    }
    if (ref.read(proxySessionControllerProvider).running) {
      return ServerSpeedRefusal.proxyMode;
    }
    if (ref.read(sessionChainProvider) != null) {
      return ServerSpeedRefusal.chained;
    }
    return null;
  }

  /// The container the tunnel carries: a fallback may have raised another one
  /// of the same server than the default.
  ({Server server, DockerContainer container})? _liveContainer() {
    final server = ref.read(activeServerProvider);
    if (server == null || server.isLocalSession) return null;
    final raised = switch (ref.read(
      runningTunnelConfigProvider,
    )?[ConfigKeys.sessionContainer]) {
      final String name => name,
      _ => null,
    };
    final named =
        ref.read(runningSessionControllerProvider)?.container ??
        raised ??
        server.defaultContainer?.containerName;
    final container = named == null
        ? null
        : server.tunnelContainerNamed(named)?.container;
    return container == null ? null : (server: server, container: container);
  }
}
