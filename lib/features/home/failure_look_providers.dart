import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/install/second_entrance.dart';
import '../../data/tunnel/failure_look.dart';
import '../../data/tunnel/probe_result.dart';
import '../../data/tunnel/probe_target.dart';
import '../../data/tunnel/server_resolvers.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/connection/connection_fallback.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/connection/failure_layers.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../servers/liveness_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/settings_providers.dart';
import '../traffic/traffic_providers.dart';
import 'connection_fallback_providers.dart';
import 'connection_providers.dart';
import 'home_cause_providers.dart';

part 'failure_look_providers.g.dart';

const AppLogger _logger = AppLogger('failure');

/// A page past 24 KB over a slow link.
const Duration _freezeTimeout = Duration(seconds: 12);

/// Only a core of XRay dials past its own session: a look beside any other live
/// tunnel would go into it.
bool _goesPast(Map<String, Object?>? running) =>
    VpnProtocol.fromWireName(
      running == null ? '' : readString(running, ConfigKeys.protocol) ?? '',
    )?.runsOnXray ??
    false;

/// The way into the active server a look may start at now, null while there is
/// none. Of the ways a walk tried, one over TCP says the most of itself.
@riverpod
ConnectionVariant? failureLookTarget(Ref ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null || server.isLocalSession) return null;
  switch (ref.watch(displayedConnectionStatusProvider)) {
    case ConnectionStatus.connecting || ConnectionStatus.disconnecting:
      return null;
    case ConnectionStatus.connected
        when !_goesPast(ref.watch(runningTunnelConfigProvider)):
      return null;
    case ConnectionStatus.connected ||
        ConnectionStatus.disconnected ||
        ConnectionStatus.failed:
  }
  final walk = ref.watch(connectionFallbackControllerProvider);
  if (walk.isRunning) return null;
  final ways = [
    if (walk.phase == FallbackPhase.exhausted)
      for (final tried in walk.tried)
        if (tried.variant.serverId == server.id) tried.variant,
    ?chosenWayOf(server),
  ];
  ConnectionVariant? first;
  for (final way in ways) {
    final look = failureLookAt(server, way);
    if (look == null) continue;
    if (look.opening != EntranceOpening.silent) return way;
    first ??= way;
  }
  return first;
}

/// Whether the home screen has a failure to explain. A network with no way out
/// explains itself.
@riverpod
bool failureLookOffered(Ref ref) {
  if (ref.watch(failureLookTargetProvider) == null) return false;
  return switch (ref.watch(homeCauseControllerProvider)) {
    HomeWarning.portal || HomeWarning.offline || HomeWarning.service => false,
    HomeWarning.silence ||
    HomeWarning.unanswered ||
    HomeWarning.starved => true,
    _ =>
      ref.watch(displayedConnectionStatusProvider) == ConnectionStatus.failed ||
          ref.watch(connectionFallbackControllerProvider).phase ==
              FallbackPhase.exhausted,
  };
}

typedef FailureLookReport = ({ConnectionVariant variant, FailureLayers layers});

/// Kept in memory until the application closes, so a later snapshot carries
/// the last look.
@Riverpod(keepAlive: true)
class FailureLookController extends _$FailureLookController {
  int _runs = 0;

  @override
  FailureLookReport? build() => null;

  /// Asks the server at once, whatever an earlier look still waits for.
  Future<void> run(ConnectionVariant variant) async {
    final snapshot = ref.read(serversControllerProvider).value;
    final server = snapshot?.servers
        .where((server) => server.id == variant.serverId)
        .firstOrNull;
    final look = server == null ? null : failureLookAt(server, variant);
    if (snapshot == null || look == null) return;

    final run = ++_runs;
    void report(FailureLayers layers) {
      if (ref.mounted && run == _runs) {
        state = (variant: variant, layers: layers);
      }
    }

    final aroundTunnel =
        ref.read(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    try {
      await findFailure(
        look,
        _sources(
          snapshot.catalog
                  .groupOf(variant.serverId)
                  ?.subscription
                  ?.serverResolvers ??
              const [],
          aroundTunnel: aroundTunnel,
        ),
        report: report,
      );
    } on Object catch (error, stack) {
      _logger.warning('The look at the server broke off', error, stack);
      final layers = state?.layers;
      if (layers != null) report(layers.copyWith(complete: true));
      return;
    }
    if (!ref.mounted || run != _runs) return;
    _logger.info('The look at the server ended: ${state?.layers.cause?.name}');
  }

  FailureSources _sources(
    List<String> resolvers, {
    required bool aroundTunnel,
  }) {
    final channel = ref.read(tunnelChannelProvider);
    return FailureSources(
      lookup: (host) => lookupServer(channel, host, [
        for (final text in resolvers) ?encryptedResolverUrl(text),
      ], onDesktop: ref.read(onDesktopHostProvider)),
      reach: ({doors = const [], document}) => channel.reachServer(
        doors: doors,
        document: document,
        timeout: failureStepTimeout,
        aroundTunnel: aroundTunnel,
      ),
      through: (target) async => switch (target) {
        XrayTarget(:final documents) => bestProbeResult(
          await ref.read(xrayProbeRunnerProvider)(
            documents,
            aroundTunnel: aroundTunnel,
          ),
        ),
        _ => await ref.read(probeRunnerProvider)(target),
      },
      freezes: (documents) => channel.checkXrayFreeze(
        documents,
        host: ref.read(freezeProbeHostControllerProvider).host,
        timeout: _freezeTimeout,
        aroundTunnel: aroundTunnel,
      ),
    );
  }
}

/// What the app itself can do about a [FailureCause].
sealed class FailureAdvice {
  const FailureAdvice();
}

final class ConnectAgain extends FailureAdvice {
  const ConnectAgain();
}

/// Another site or port, both set there.
final class OpenXraySettings extends FailureAdvice {
  const OpenXraySettings();
}

final class SwitchProtocol extends FailureAdvice {
  const SwitchProtocol(this.container);

  final ContainerConfig container;
}

final class AddSecondEntrance extends FailureAdvice {
  const AddSecondEntrance();
}

final class OpenServer extends FailureAdvice {
  const OpenServer();
}

/// Null where only a person can help: another network, or a new key from the
/// owner.
FailureAdvice? failureAdviceFor(
  FailureCause cause, {
  required Server server,
  required String containerName,
}) {
  final owned = server.credentials != null;
  final onXray = _runsOnXray(server.tunnelContainerNamed(containerName));
  final other = server.tunnelContainers
      .where((it) => it.isConnectable && _runsOnXray(it) != onXray)
      .firstOrNull;
  final openServer = owned ? const OpenServer() : null;
  return switch (cause) {
    FailureCause.none => const ConnectAgain(),
    FailureCause.portClosed ||
    FailureCause.portBlocked ||
    FailureCause.siteNameCut ||
    FailureCause.siteUnfit ||
    FailureCause.handshakeCut when owned => const OpenXraySettings(),
    FailureCause.portClosed ||
    FailureCause.portBlocked ||
    FailureCause.siteNameCut ||
    FailureCause.siteUnfit ||
    FailureCause.handshakeCut ||
    FailureCause.frozen ||
    FailureCause.entranceSilent ||
    FailureCause.undetermined when other != null => SwitchProtocol(other),
    FailureCause.entranceSilent || FailureCause.undetermined
        when !onXray && canAddSecondEntrance(server) =>
      const AddSecondEntrance(),
    FailureCause.serverSilent ||
    FailureCause.keyRefused ||
    FailureCause.foreignServer ||
    FailureCause.nothingThrough ||
    FailureCause.entranceSilent ||
    FailureCause.undetermined => openServer,
    FailureCause.portClosed ||
    FailureCause.portBlocked ||
    FailureCause.siteNameCut ||
    FailureCause.siteUnfit ||
    FailureCause.handshakeCut ||
    FailureCause.frozen ||
    FailureCause.nameMissing ||
    FailureCause.nameMisled ||
    FailureCause.unasked => null,
  };
}

bool _runsOnXray(ContainerConfig? container) =>
    container?.container?.protocol.runsOnXray ?? false;
