import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/config/managed_rules_codec.dart';
import '../../data/config/port_forwarding_codec.dart';
import '../../data/config/port_range_codec.dart';
import '../../data/subscription/provider_rules_codec.dart';
import '../../data/install/access_release.dart';
import '../../data/install/host_ports.dart';
import '../../data/install/managed_rules_dns.dart';
import '../../data/install/obfuscation_handover.dart';
import '../../data/install/port_mapper_leases.dart';
import '../../data/install/patches/access_limits_patch.dart';
import '../../data/install/patches/isolation_patch.dart';
import '../../data/install/patches/key_expiry_patch.dart';
import '../../data/install/patches/outbound_address_patch.dart';
import '../../data/install/patches/warp_exit_patch.dart';
import '../../data/install/exit_ban.dart';
import '../../domain/server/exit_ban.dart';
import '../../data/install/server_patch.dart';
import '../../data/install/xray_server_apply.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/port_forwarding.dart';
import '../../domain/server/port_lease.dart';
import '../../domain/server/port_range.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/traffic/checked_service.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'servers_providers.dart';

part 'server_patches_providers.g.dart';

@immutable
final class ContainerPatchesView {
  const ContainerPatchesView({
    required this.container,
    required this.docker,
    required this.patches,
    this.states = const {},
    this.prechecks = const {},
    this.live = const {},
  });

  final ContainerConfig container;
  final DockerContainer docker;
  final List<ServerPatch> patches;

  /// Empty until the server has been asked.
  final Map<ServerPatchId, ServerPatchState> states;
  final Map<ServerPatchId, PatchPrecheck> prechecks;

  /// Only for the applied patches that run a service.
  final Map<ServerPatchId, PatchLiveStatus> live;

  ServerPatchState stateOf(ServerPatchId id) =>
      states[id] ?? ServerPatchState.unknown;

  /// Not an error: the server may have been changed by hand or another client.
  bool disagreesAbout(ServerPatchId id) {
    final state = states[id];
    if (state == null || state == ServerPatchState.unknown) return false;
    return container.hasPatch(id) != (state == ServerPatchState.applied);
  }
}

/// The machine's forwarding rules that are not ours, never touched.
@riverpod
Future<List<ForeignForward>> foreignForwards(Ref ref, String serverId) async {
  final servers =
      ref.watch(serversControllerProvider).value?.servers ?? const <Server>[];
  for (final server in servers) {
    if (server.id != serverId) continue;
    if (server.credentials == null) return const [];
    return withServerSession(ref, server, readForeignForwards);
  }
  return const [];
}

/// The ports the devices holding a key took from the pool of [containerName].
/// Empty without SSH or a pool.
@riverpod
class MapperLeases extends _$MapperLeases {
  @override
  Future<List<PortLease>> build(String serverId, String containerName) async {
    final server = _server();
    final container = server?.tunnelContainerNamed(containerName);
    if (server == null || container == null || server.credentials == null) {
      return const [];
    }
    final pool = decodePortForwarding(
      container.settingsOfPatch(ServerPatchId.portForwarding),
    ).pool;
    if (pool.isEmpty) return const [];
    return withServerSession(
      ref,
      server,
      (session) => readMapperLeases(session, containerName),
    );
  }

  Server? _server() =>
      ref.watch(serversControllerProvider).value?.servers.withId(serverId);

  /// False where the device had let it go already.
  Future<bool> drop(PortLease lease) async {
    final server = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(serverId);
    if (server == null) return false;
    final dropped = await withServerSession(
      ref,
      server,
      (session) => dropMapperLease(session, containerName, lease),
    );
    if (ref.mounted) ref.invalidateSelf();
    return dropped;
  }
}

/// Holds the patches and the caller behind [ref] until [action] ends, see
/// [keepingAlive].
Future<T> withServerPatches<T>(
  Ref ref,
  String serverId,
  Future<T> Function(ServerPatchesController patches) action,
) => keepingAlive(ref, () async {
  final subscription = ref.listen(
    serverPatchesControllerProvider(serverId),
    (_, _) {},
  );
  try {
    return await action(
      ref.read(serverPatchesControllerProvider(serverId).notifier),
    );
  } finally {
    subscription.close();
  }
});

/// The record draws the list at once. The server probe wins on disagreement.
@riverpod
class ServerPatchesController extends _$ServerPatchesController {
  static const ServerPatchRegistry _registry = ServerPatchRegistry();
  static const ServerPatchRunner _runner = ServerPatchRunner();

  @override
  Future<List<ContainerPatchesView>> build(String serverId) async {
    final server = _serverOf(serverId);
    if (server == null) return const [];

    final offered = _offeredOn(server);
    if (offered.isEmpty || server.credentials == null) return offered;

    return withServerSession(ref, server, (session) async {
      final probed = <ContainerPatchesView>[];
      for (final view in offered) {
        probed.add(await _probe(session, view));
      }
      return probed;
    });
  }

  Future<Result<void>> apply(
    String containerName,
    ServerPatch patch, {
    Map<String, Object?> settings = const {},
  }) => _write(
    containerName,
    patch,
    (stored) => settings.isEmpty ? stored : settings,
  );

  Future<Result<void>> remove(String containerName, ServerPatch patch) =>
      _write(containerName, patch, (_) => null);

  /// [settings] is worked out of the stored ones when the write's turn comes.
  /// Null takes the patch off.
  Future<Result<void>> _write(
    String containerName,
    ServerPatch patch,
    Map<String, Object?>? Function(Map<String, Object?> stored) settings,
  ) => _run(containerName, (session, container, docker) async {
    final stored = container.settingsOfPatch(patch.id);
    final wanted = settings(stored);
    final context = ServerPatchContext(
      session: session,
      container: container,
      docker: docker,
      settings: wanted ?? stored,
    );
    if (wanted == null) {
      await _runner.remove(patch, context);
      return container.withoutPatch(patch.id);
    }
    return container.withPatch(patch.id, await _runner.apply(patch, context));
  });

  /// The first rule or pool applies the patch, and taking the last away
  /// removes it.
  Future<Result<void>> setPortForwarding(
    String containerName,
    PortForwarding forwarding,
  ) {
    final patch = _registry.byId(ServerPatchId.portForwarding);
    if (patch == null) return _missingPatch();
    if (forwarding.isEmpty) return remove(containerName, patch);
    return apply(
      containerName,
      patch,
      settings: encodePortForwarding(forwarding),
    );
  }

  /// Takes the rest of the set as it is stored, so a grant made from an
  /// access never drops a rule or the pool.
  Future<Result<void>> grantPorts(
    String containerName,
    Iterable<String> addresses,
    int? limit,
  ) {
    final patch = _registry.byId(ServerPatchId.portForwarding);
    if (patch == null) return _missingPatch();
    return _write(containerName, patch, (stored) {
      final granted = decodePortForwarding(stored).granting(addresses, limit);
      return granted.isEmpty ? null : encodePortForwarding(granted);
    });
  }

  /// For accesses on their way out, see [closePortsTo].
  Future<Result<void>> closePorts(
    String containerName,
    Iterable<String> addresses,
  ) => _run(
    containerName,
    (session, container, docker) => closePortsTo(
      session: session,
      container: container,
      docker: docker,
      addresses: addresses,
      runner: _runner,
    ),
  );

  /// Publishes [rules], an empty list too: it is how the devices learn the set
  /// is gone. Null takes the set off, and `/rules` answers 404. A container
  /// installed before its responder gets one first.
  Future<Result<void>> setManagedRules(
    String containerName,
    List<TrafficRule>? rules,
  ) {
    final patch = _registry.byId(ServerPatchId.managedRules);
    if (patch == null) return _missingPatch();
    if (rules == null) return remove(containerName, patch);
    return _run(containerName, (session, container, docker) async {
      final laid = container.hasPatch(ServerPatchId.tunnelResponder)
          ? container
          : await layTunnelResponder(
              session: session,
              container: container,
              docker: docker,
              runner: _runner,
            );
      final stored = await _runner.apply(
        patch,
        ServerPatchContext(
          session: session,
          container: laid,
          docker: docker,
          settings: managedRulesRequest(rules),
        ),
      );
      return laid.withPatch(patch.id, stored);
    });
  }

  /// A null range removes the patch.
  Future<Result<void>> setPortRange(
    String containerName,
    ServerPortRange? range,
  ) {
    final patch = _registry.byId(ServerPatchId.portRange);
    if (patch == null) return _missingPatch();
    if (range == null) return remove(containerName, patch);
    return apply(containerName, patch, settings: encodePortRange(range));
  }

  /// Null removes the patch.
  Future<Result<void>> setOutboundAddress(
    String containerName,
    String? address, {
    bool separateEgress = false,
  }) {
    final patch = _registry.byId(ServerPatchId.outboundAddress);
    if (patch == null) return _missingPatch();
    if (address == null || address.isEmpty) return remove(containerName, patch);
    return apply(
      containerName,
      patch,
      settings: {
        OutboundAddressPatch.addressKey: address,
        if (separateEgress) OutboundAddressPatch.separateEgressKey: true,
      },
    );
  }

  /// An empty set removes the patch.
  Future<Result<void>> setWarpServices(
    String containerName,
    Set<CheckedService> services,
  ) {
    final patch = _registry.byId(ServerPatchId.warpExit);
    if (patch == null) return _missingPatch();
    if (services.isEmpty) return remove(containerName, patch);
    return apply(
      containerName,
      patch,
      settings: WarpExitPatch.encodeServices(services),
    );
  }

  /// An empty set removes the patch.
  Future<Result<void>> setExitBans(String containerName, Set<ExitBan> bans) {
    final patch = _registry.byId(ServerPatchId.exitBan);
    if (patch == null) return _missingPatch();
    if (bans.isEmpty) return remove(containerName, patch);
    return apply(containerName, patch, settings: encodeExitBans(bans));
  }

  Future<Result<void>> setIsolatedAddresses(
    String containerName,
    Iterable<String> addresses,
  ) {
    final patch = _registry.byId(ServerPatchId.isolation);
    if (patch == null) return _missingPatch();
    if (addresses.isEmpty) return remove(containerName, patch);
    return apply(
      containerName,
      patch,
      settings: encodeIsolatedAddresses(addresses),
    );
  }

  /// An empty set removes the patch.
  Future<Result<void>> setKeyExpiry(
    String containerName,
    Map<String, DateTime> deadlines, {
    int? hour,
  }) {
    final patch = _registry.byId(ServerPatchId.keyExpiry);
    if (patch == null) return _missingPatch();
    return _write(
      containerName,
      patch,
      (stored) => deadlines.isEmpty
          ? null
          : encodeKeyExpiry(
              deadlines,
              hour: hour ?? decodeKeyExpiryHour(stored),
            ),
    );
  }

  /// Beside the deadlines already stored, for an access issued with one.
  Future<Result<void>> addKeyExpiry(
    String containerName,
    String clientId,
    DateTime deadline,
  ) {
    final patch = _registry.byId(ServerPatchId.keyExpiry);
    if (patch == null) return _missingPatch();
    return _write(
      containerName,
      patch,
      (stored) => encodeKeyExpiry({
        ...decodeKeyExpiryDeadlines(stored),
        clientId: deadline,
      }, hour: decodeKeyExpiryHour(stored)),
    );
  }

  /// No limits left removes the patch. Without [ceiling] the stored one stays,
  /// and a null rate in it takes the ceiling away.
  Future<Result<void>> setAccessLimits(
    String containerName,
    Map<String, AccessLimitEntry> limits, {
    ({int? kbits})? ceiling,
  }) {
    final patch = _registry.byId(ServerPatchId.accessLimits);
    if (patch == null) return _missingPatch();
    return _write(containerName, patch, (stored) {
      final shared = ceiling == null
          ? decodeContainerCeiling(stored)
          : ceiling.kbits;
      return limits.isEmpty && shared == null
          ? null
          : encodeAccessLimits(limits, ceiling: shared);
    });
  }

  Future<Result<void>> _missingPatch() => Future.value(
    const Result.failure(ConfigFailure(ConfigFailureReason.missing)),
  );

  /// The set AmneziaDNS answers to every key of the server. A container with
  /// a set of its own takes this one too. [openXray] lets the XRay entrances
  /// through to it, which restarts them. Null takes the set off AmneziaDNS.
  Future<Result<void>> setServerManagedRules(
    List<TrafficRule>? rules, {
    bool openXray = false,
  }) async {
    final published = await _serially(
      () => _publishOnAmneziaDns(rules, openXray: openXray),
    );
    if (published is Failure || rules == null) return published;
    for (final container
        in _serverOf(serverId)?.tunnelContainers ?? const <ContainerConfig>[]) {
      if (!container.hasPatch(ServerPatchId.managedRules)) continue;
      final carried = await setManagedRules(container.containerName, rules);
      if (carried case Failure()) return carried;
    }
    return published;
  }

  Future<Result<void>> _publishOnAmneziaDns(
    List<TrafficRule>? rules, {
    required bool openXray,
  }) async {
    final server = _serverOf(serverId);
    final record = server == null ? null : amneziaDnsRecordOf(server);
    if (server == null || record == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }

    state = const AsyncLoading();
    try {
      await withServerSession(ref, server, (session) async {
        if (rules == null) {
          await withdrawFromAmneziaDns(session);
          return;
        }
        await publishOnAmneziaDns(session, providerRuleSetDocument(rules));
        if (!openXray) return;
        for (final docker in _xrayOf(server)) {
          await allowAmneziaDnsOn(session, docker);
        }
      });
    } on AppFailure catch (failure) {
      ref.invalidateSelf();
      return Result.failure(failure);
    }
    final saved = await _store(
      rules == null
          ? record.withoutPatch(ServerPatchId.managedRules)
          : record.withPatch(
              ServerPatchId.managedRules,
              encodeManagedRulesSettings(amneziaDnsRulesSource, rules),
            ),
    );
    ref.invalidateSelf();
    return saved;
  }

  /// Whether an XRay entrance still drops what goes to AmneziaDNS beyond names.
  Future<Result<bool>> xrayBlocksManagedRules() async {
    final server = _serverOf(serverId);
    if (server == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    final dockers = _xrayOf(server);
    if (dockers.isEmpty) return const Success(false);
    try {
      return Success(
        await withServerSession(ref, server, (session) async {
          for (final docker in dockers) {
            if (await xrayBlocksAmneziaDns(session, docker)) return true;
          }
          return false;
        }),
      );
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    }
  }

  static List<DockerContainer> _xrayOf(Server server) => [
    for (final container in server.tunnelContainers)
      if (container.container case final DockerContainer docker
          when docker == DockerContainer.xray ||
              docker == DockerContainer.ssXray)
        docker,
  ];

  Future<Result<void>> _store(ContainerConfig container) => ref
      .read(serversControllerProvider.notifier)
      .edit(serverId, (server) => server.withContainer(container));

  Future<void> _queue = Future<void>.value();

  /// One at a time, so each write starts from the record the one before it
  /// left.
  Future<T> _serially<T>(Future<T> Function() step) {
    final next = _queue.then((_) => step());
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<Result<void>> _run(
    String containerName,
    Future<ContainerConfig> Function(
      SshSession session,
      ContainerConfig container,
      DockerContainer docker,
    )
    action,
  ) => _serially(() async {
    final server = _serverOf(serverId);
    final container = server?.tunnelContainerNamed(containerName);
    final docker = container?.container;
    if (server == null || container == null || docker == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }

    state = const AsyncLoading();
    try {
      final updated = await withServerSession(
        ref,
        server,
        (session) => action(session, container, docker),
      );
      final saved = await _store(updated);
      ref.invalidateSelf();
      return saved;
    } on AppFailure catch (failure) {
      ref.invalidateSelf();
      return Result.failure(failure);
    }
  });

  Future<ContainerPatchesView> _probe(
    SshSession session,
    ContainerPatchesView view,
  ) async {
    final states = <ServerPatchId, ServerPatchState>{};
    final prechecks = <ServerPatchId, PatchPrecheck>{};
    final live = <ServerPatchId, PatchLiveStatus>{};

    for (final patch in view.patches) {
      final context = ServerPatchContext(
        session: session,
        container: view.container,
        docker: view.docker,
        settings: view.container.settingsOfPatch(patch.id),
      );
      states.addAll(await _runner.probeAll([patch], context));
      prechecks[patch.id] = await _precheck(patch, context);
      if (patch case final LiveStatusPatch running
          when states[patch.id] == ServerPatchState.applied) {
        if (await _liveStatus(running, context)
            case final PatchLiveStatus status) {
          live[patch.id] = status;
        }
      }
    }

    return ContainerPatchesView(
      container: view.container,
      docker: view.docker,
      patches: view.patches,
      states: states,
      prechecks: prechecks,
      live: live,
    );
  }

  Future<PatchLiveStatus?> _liveStatus(
    LiveStatusPatch patch,
    ServerPatchContext context,
  ) async {
    try {
      return await patch.liveStatus(context);
    } on AppFailure {
      return null;
    }
  }

  /// A precheck that could not run is not a refusal.
  Future<PatchPrecheck> _precheck(
    ServerPatch patch,
    ServerPatchContext context,
  ) async {
    try {
      return await patch.precheck(context);
    } on AppFailure {
      return const PatchPrecheck.ready();
    }
  }

  List<ContainerPatchesView> _offeredOn(Server server) => [
    for (final container in server.tunnelContainers)
      if (container.container case final DockerContainer docker)
        if (_registry.forContainer(docker) case final patches
            when patches.isNotEmpty)
          ContainerPatchesView(
            container: container,
            docker: docker,
            patches: patches,
          ),
  ];

  Server? _serverOf(String id) =>
      ref.read(serversControllerProvider).value?.servers.withId(id);
}
