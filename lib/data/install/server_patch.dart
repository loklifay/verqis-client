import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'freebsd_host.dart';
import 'patch_entrypoint.dart';
import 'patch_host_hooks.dart';
import 'patches/access_limits_patch.dart';
import 'patches/antiscan_patch.dart';
import 'patches/bbr_patch.dart';
import 'patches/connection_rate_patch.dart';
import 'patches/exit_ban_patch.dart';
import 'patches/inner_network_patch.dart';
import 'patches/ipv6_patch.dart';
import 'patches/isolation_patch.dart';
import 'patches/journal_cap_patch.dart';
import 'patches/key_expiry_patch.dart';
import 'patches/managed_rules_patch.dart';
import 'patches/multihop_patch.dart';
import 'patches/outbound_address_patch.dart';
import 'patches/ping_quiet_patch.dart';
import 'patches/port_forwarding_patch.dart';
import 'patches/port_range_patch.dart';
import 'patches/probe_responder_patch.dart';
import 'patches/pq_psk_patch.dart';
import 'patches/tor_onion_patch.dart';
import 'patches/tunnel_responder_patch.dart';
import 'patches/warp_exit_patch.dart';

const AppLogger _logger = AppLogger('patch');

@immutable
final class ServerPatchContext {
  const ServerPatchContext({
    required this.session,
    required this.container,
    required this.docker,
    this.settings = const {},
    this.applying = false,
  });

  final SshSession session;
  final ContainerConfig container;
  final DockerContainer docker;

  /// What the last apply kept in the server record. Empty if never applied.
  final Map<String, Object?> settings;

  /// Only then may a precheck change the machine, such as fetch a tool.
  final bool applying;

  ServerPatchContext get whileApplying => ServerPatchContext(
    session: session,
    container: container,
    docker: docker,
    settings: settings,
    applying: true,
  );

  String get containerName => container.containerName;

  /// Empty for a container that raises none, such as XRay.
  String get tunnelInterface => switch (docker) {
    DockerContainer.awg2 ||
    DockerContainer.awg ||
    DockerContainer.awgAlt ||
    DockerContainer.wireGuard => containerPathsOf(docker).interface,
    DockerContainer.xray ||
    DockerContainer.ssXray ||
    DockerContainer.ipsec ||
    DockerContainer.openVpn ||
    DockerContainer.local => '',
  };
}

enum PatchNotice {
  /// Stops every container on the machine for a moment, not only ours.
  dockerDaemonRestart,

  /// Configs already handed out are not rewritten.
  reissueConfigs,

  /// The same, with the way an access gets its address without a new issue.
  ipv6PerAccess,

  internetExposure,

  /// XRay reads its config only at start, so every session drops.
  containerRestart,

  /// The same, but not now: each time an access runs out.
  restartOnExpiry,
}

/// Asked by the screen and again by the runner, since some changes cannot be
/// rolled back.
@immutable
final class PatchPrecheck {
  const PatchPrecheck.ready({
    this.notices = const {},
    this.detail = '',
    this.affected = const [],
  }) : blocked = null;

  const PatchPrecheck.blocked(PatchFailureReason reason, {this.detail = ''})
    : blocked = reason,
      notices = const {},
      affected = const [];

  final PatchFailureReason? blocked;
  final Set<PatchNotice> notices;

  /// An identifier or a number, never a translated word.
  final String detail;

  /// The accesses this patch will not reach, by name.
  final List<String> affected;

  bool get canApply => blocked == null;
}

@immutable
final class PatchApplication {
  const PatchApplication({
    this.settings = const {},
    this.containerHook = '',
    this.containerStopHook = '',
    this.hostHook = '',
    this.hostSchedule,
  });

  final Map<String, Object?> settings;

  /// Idempotent shell doing what `apply` did, re-run at every container start.
  final String containerHook;

  /// Run as the container stops, with [containerHook] only.
  final String containerStopHook;

  final String hostHook;

  /// When [hostHook] also runs besides every start.
  final HostSchedule? hostSchedule;
}

/// Also decides whether the install wizard can offer the patch.
enum PatchControl {
  toggle,

  withScreen,

  /// Switched per item elsewhere. The patch list only shows the state.
  elsewhere,

  /// Laid down with the container and kept by the features that need it. The
  /// patch list only shows the state.
  withContainer,
}

/// A named, reversible change made on top of the stock installation.
abstract interface class ServerPatch {
  ServerPatchId get id;

  PatchControl get control;

  Set<DockerContainer> get containers;

  Future<PatchPrecheck> precheck(ServerPatchContext context);

  /// The returned hooks are run by the runner, now and at every start.
  Future<PatchApplication> apply(ServerPatchContext context);

  /// Idempotent, and safe on a never or half applied server.
  Future<void> remove(ServerPatchContext context);

  Future<ServerPatchState> probe(ServerPatchContext context);
}

/// A patch running a service of its own, whose health the state alone hides.
abstract interface class LiveStatusPatch {
  /// Null when the service said nothing yet or could not be read.
  Future<PatchLiveStatus?> liveStatus(ServerPatchContext context);
}

/// Ping quiet is on by default, as the stock firewall script drops echo too.
/// The inner network, as whoever hands out a key does not know it is open.
const Set<ServerPatchId> defaultPatches = <ServerPatchId>{
  ServerPatchId.pingQuiet,
  ServerPatchId.innerNetwork,
};

/// Not a choice: laid down with every new container of [protocol], so the keys
/// issued before anything is published already know where to ask.
Set<ServerPatchId> patchesInstalledWith(VpnProtocol protocol) => {
  if (protocol == VpnProtocol.awg) ServerPatchId.tunnelResponder,
};

@immutable
final class ServerPatchRegistry {
  const ServerPatchRegistry([List<ServerPatch>? patches])
    : _patches = patches ?? _all;

  static const List<ServerPatch> _all = <ServerPatch>[
    Ipv6Patch(),
    PortForwardingPatch(),
    PortRangePatch(),
    IsolationPatch(),
    BbrPatch(),
    KeyExpiryPatch(),
    AccessLimitsPatch(),
    PingQuietPatch(),
    AntiscanPatch(),
    InnerNetworkPatch(),
    JournalCapPatch(),
    OutboundAddressPatch(),
    MultihopPatch(),
    ConnectionRatePatch(),
    PqPskPatch(),
    ProbeResponderPatch(),
    TorOnionPatch(),
    WarpExitPatch(),
    ExitBanPatch(),
    ManagedRulesPatch(),
    TunnelResponderPatch(),
  ];

  final List<ServerPatch> _patches;

  List<ServerPatch> get all => _patches;

  List<ServerPatch> forContainer(DockerContainer? container) => [
    for (final patch in _patches)
      if (container != null && patch.containers.contains(container)) patch,
  ];

  ServerPatch? byId(ServerPatchId id) {
    for (final patch in _patches) {
      if (patch.id == id) return patch;
    }
    return null;
  }
}

/// Owns the wrapper, the hooks, and rolling back a failed apply.
final class ServerPatchRunner {
  const ServerPatchRunner();

  /// Returns what the patch wants kept in the server record. The host hook
  /// runs through the agent, exactly as after a reboot.
  Future<Map<String, Object?>> apply(
    ServerPatch patch,
    ServerPatchContext given,
  ) async {
    await requireDocker(given.session);
    final context = given.whileApplying;
    await _adoptLegacyNames(context);

    final check = await patch.precheck(context);
    if (check.blocked case final PatchFailureReason reason) {
      throw PatchFailure(reason, detail: check.detail);
    }

    try {
      final applied = await patch.apply(context);

      if (applied.hostHook.isNotEmpty || applied.containerHook.isNotEmpty) {
        await installHostRunner(context.session);
      }

      if (applied.containerHook.isNotEmpty) {
        await installEntrypointWrapper(
          session: context.session,
          container: context.containerName,
          tunnelInterface: context.tunnelInterface,
        );
        await writeEntrypointHook(
          session: context.session,
          container: context.containerName,
          id: patch.id,
          hook: applied.containerHook,
        );
        await writeEntrypointStopHook(
          session: context.session,
          container: context.containerName,
          id: patch.id,
          hook: applied.containerStopHook,
        );
        await context.session.run(
          'sudo docker exec -i ${context.containerName} '
          'sh ${PatchEntrypoint.hookPath(patch.id)}',
        );
        await writeContainerHookOnHost(
          session: context.session,
          container: context.containerName,
          id: patch.id,
          hook: applied.containerHook,
        );
      }

      if (applied.hostHook.isNotEmpty) {
        await writeHostHook(
          session: context.session,
          container: context.containerName,
          id: patch.id,
          hook: applied.hostHook,
          schedule: applied.hostSchedule,
        );
        await context.session.run(
          PatchHostHooks.runHookCommand(
            PatchHostHooks.hookPath(context.containerName, patch.id),
          ),
        );
      } else {
        await removeHostHook(
          session: context.session,
          container: context.containerName,
          id: patch.id,
        );
      }

      return applied.settings;
    } on Object {
      await _rollBack(patch, context);
      rethrow;
    }
  }

  Future<void> remove(ServerPatch patch, ServerPatchContext context) async {
    await _adoptLegacyNames(context);
    await patch.remove(context);
    await removeEntrypointHook(
      session: context.session,
      container: context.containerName,
      id: patch.id,
    );
    await removeHostHook(
      session: context.session,
      container: context.containerName,
      id: patch.id,
    );
    await removeContainerHookFromHost(
      session: context.session,
      container: context.containerName,
      id: patch.id,
    );

    final remaining = await entrypointHooksOn(
      context.session,
      context.containerName,
    );
    if (remaining.isEmpty) {
      await removeEntrypointWrapper(
        session: context.session,
        container: context.containerName,
      );
    }
    if (!await hasHostHooks(context.session)) {
      await removeHostRunner(context.session);
    }
  }

  Future<Map<ServerPatchId, ServerPatchState>> probeAll(
    List<ServerPatch> patches,
    ServerPatchContext context,
  ) async {
    await requireDocker(context.session);
    final states = <ServerPatchId, ServerPatchState>{};
    for (final patch in patches) {
      try {
        states[patch.id] = await patch.probe(context);
      } on AppFailure catch (failure, stackTrace) {
        _logger.failure(
          'Probe of ${patch.id.wireName} failed',
          failure,
          stackTrace,
        );
        states[patch.id] = ServerPatchState.unknown;
      }
    }
    return states;
  }

  /// Whatever the patch writes lands beside what an older client left, so
  /// that is moved to Verqis's names first.
  Future<void> _adoptLegacyNames(ServerPatchContext context) async {
    await adoptLegacyHost(context.session);
    try {
      await adoptLegacyContainerLayout(context.session, context.containerName);
    } on ServerFailure catch (failure) {
      // A container that is gone has no layout to move, and its rules must still come off.
      if (failure.reason != ServerFailureReason.containerMissing) rethrow;
    }
  }

  Future<void> _rollBack(ServerPatch patch, ServerPatchContext context) async {
    try {
      await remove(patch, context);
    } on Object catch (error, stackTrace) {
      _logger.warning(
        'Rolling ${patch.id.wireName} back failed',
        error,
        stackTrace,
      );
    }
  }
}
