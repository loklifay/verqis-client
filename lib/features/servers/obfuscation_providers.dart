import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/config/awg_conf.dart';
import '../../data/config/awg_generator.dart';
import '../../data/config/multihop_codec.dart';
import '../../data/config/obfuscation_handover_codec.dart';
import '../../data/config/protocol_codec.dart';
import '../../data/config/second_obfuscation.dart';
import '../../data/install/clients_table.dart';
import '../../data/install/multihop_link.dart';
import '../../data/install/patches/multihop_patch.dart';
import '../../data/install/device_directory.dart';
import '../../data/install/obfuscation_handover.dart';
import '../../data/install/obfuscation_rotation.dart';
import '../../data/share/issued_configs.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../home/connection_providers.dart';
import '../share/share_providers.dart';
import 'multihop_providers.dart';
import 'server_patches_providers.dart';
import 'servers_providers.dart';

part 'obfuscation_providers.g.dart';

/// The set is read off the container: the stored config can be stale after an
/// edit by hand or by the original client.
@immutable
final class ObfuscationView {
  const ObfuscationView({
    required this.container,
    required this.docker,
    required this.current,
    required this.accesses,
    this.previous,
    this.ownClientId,
    this.prepared,
    this.takers = const {},
  });

  final ContainerConfig container;
  final DockerContainer docker;

  final Map<String, Object?> current;

  final List<ServerClient> accesses;

  final Map<String, Object?>? previous;

  final String? ownClientId;

  /// The set the container's responder hands its devices ahead of the switch.
  final Map<String, String>? prepared;

  /// The tunnel addresses that fetched [prepared].
  final Set<String> takers;

  bool get canRollBack => previous != null;

  List<ServerClient> get others => [
    for (final access in accesses)
      if (access.clientId != ownClientId) access,
  ];

  /// The other accesses that already hold [prepared].
  List<ServerClient> get prepareTaken => [
    for (final access in others)
      if (access.addresses.any(takers.contains)) access,
  ];

  AwgVersion? get version => awgVersionOf(current);
}

/// Never cached across screens: the file can be edited by somebody else.
@riverpod
class ObfuscationController extends _$ObfuscationController {
  @override
  Future<ObfuscationView> build(String serverId, String containerName) =>
      _load();

  Future<void> refresh() async {
    state = const AsyncLoading<ObfuscationView>();
    state = await AsyncValue.guard(_load);
  }

  /// The server goes first, so a refusal leaves the local configs matching it.
  Future<Result<void>> apply(Map<String, Object?> settings) => _rotate(
    (session, docker) => applyServerObfuscation(
      session: session,
      container: docker,
      settings: settings,
    ),
  );

  /// A rotation like any other: holders of the newer file need the older one.
  Future<Result<void>> rollBack() => _rotate(
    (session, docker) =>
        rollbackServerObfuscation(session: session, container: docker),
  );

  /// Hands [settings], as far as the engine takes them, to the devices of the
  /// container from inside the tunnel. The interface stays as it is.
  Future<Result<void>> prepare(Map<String, Object?> settings) =>
      _layResponder((session, container, docker) async {
        final written = await obfuscationTheEngineTakes(
          session: session,
          container: docker,
          settings: settings,
        );
        return layTunnelResponder(
          session: session,
          container: container,
          docker: docker,
          prepared: preparedObfuscationDocument(written),
        );
      });

  /// The devices that fetched the set drop it at their next session.
  Future<Result<void>> withdraw() => _layResponder(
    (session, container, docker) => layTunnelResponder(
      session: session,
      container: container,
      docker: docker,
    ),
  );

  /// The rotation onto exactly the set the devices were handed. The accesses
  /// that fetched it are not waiting for a file.
  Future<Result<void>> applyPrepared() {
    var taken = const <String>{};
    return _rotate((session, docker) async {
      final prepared = await readPreparedObfuscation(
        session: session,
        container: docker,
      );
      if (prepared == null) {
        throw const ConfigFailure(ConfigFailureReason.missing);
      }
      taken = await readObfuscationTakers(session: session, container: docker);
      return applyServerObfuscation(
        session: session,
        container: docker,
        settings: prepared,
      );
    }, taken: () => taken);
  }

  Future<void> markHanded(String clientId) => ref
      .read(staleAccessesControllerProvider.notifier)
      .handed(
        IssuedAccess(
          serverId: serverId,
          containerName: containerName,
          clientId: clientId,
        ),
      );

  Future<Result<void>> _rotate(
    Future<Map<String, Object?>> Function(SshSession, DockerContainer) action, {
    Set<String> Function()? taken,
  }) async {
    final server = _server();
    final container = server?.tunnelContainerNamed(containerName);
    final docker = container?.container;
    if (server == null || container == null || docker == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }

    final view = state.value;
    final held = ref.keepAlive();
    final bool resume;
    switch (await ref
        .read(connectionStateControllerProvider.notifier)
        .standDownFor(server.id)) {
      case Success(:final value):
        resume = value;
      case Failure(:final failure):
        held.close();
        return Result.failure(failure);
    }
    state = const AsyncLoading<ObfuscationView>();
    try {
      final (applied, laid) = await withServerSession(ref, server, (
        session,
      ) async {
        final applied = await action(session, docker);
        final laid = container.hasPatch(ServerPatchId.tunnelResponder)
            ? await layTunnelResponder(
                session: session,
                container: container,
                docker: docker,
              )
            : container;
        return (applied, laid);
      });
      final settings = obfuscationFor(docker, applied);

      final saved = await ref
          .read(serversControllerProvider.notifier)
          .replace(server.withContainer(containerOnSet(laid, settings)));
      await _carryIssuedOver(settings);
      await _carryChainsOver(settings);
      await _markStale(view, taken?.call() ?? const {});
      return saved;
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    } finally {
      if (resume) {
        await ref.read(connectionStateControllerProvider.notifier).connect();
      }
      held.close();
      if (ref.mounted) ref.invalidateSelf();
    }
  }

  /// Otherwise sharing an access again would hand out the stale file.
  Future<void> _carryIssuedOver(Map<String, Object?> settings) async {
    final issued = ref.read(issuedConfigsControllerProvider.notifier);
    final held = await ref.read(issuedConfigsControllerProvider.future);

    for (final access in held.accessesOf(serverId, containerName)) {
      final stored = held[access];
      if (stored == null || stored.protocolConfig.client.isEmpty) continue;
      final client = clientWithObfuscation(
        stored.protocolConfig.client,
        settings,
      );
      await issued.remember(
        access,
        ContainerConfig(
          containerName: stored.containerName,
          protocolConfig: AwgProtocolConfig(
            server: stored.protocolConfig.server,
            client: client,
            clientConfig: decodeWireGuardClient(client),
          ),
        ),
      );
    }
  }

  /// A chain link lives in the entry's patch settings, not `IssuedConfigs`,
  /// and dials the old set silently otherwise. Unreachable entries are named.
  Future<void> _carryChainsOver(Map<String, Object?> settings) async {
    final servers =
        ref.read(serversControllerProvider).value?.servers ?? const [];
    final leftBehind = <String>[];

    for (final entry in servers) {
      for (final container in entry.tunnelContainers) {
        final link = decodeMultihop(
          container.settingsOfPatch(ServerPatchId.multihop),
        );
        if (link?.exitServerId != serverId ||
            link?.exitContainer != containerName ||
            link == null) {
          continue;
        }

        final carried = link.onSet(
          config: hopConfigFrom(writeAwgObfuscation(link.config, settings)),
          signatures: hopSignaturesOf(settings),
          packetCost: packetCostOf(settings),
        );
        final applied = await withServerPatches(
          ref,
          entry.id,
          (patches) => patches.apply(
            container.containerName,
            const MultihopPatch(),
            settings: encodeMultihop(carried),
          ),
        );
        if (applied is Failure<void>) leftBehind.add(entry.name);
      }
    }

    ref.read(chainsLeftBehindProvider.notifier).record(leftBehind);
  }

  /// Written whole: a second rotation makes every earlier file stale too.
  /// An access whose tunnel address fetched the set ahead is not stale, since
  /// inside the tunnel that address cannot be forged.
  Future<void> _markStale(ObfuscationView? view, Set<String> taken) async {
    if (view == null) return;
    await ref.read(staleAccessesControllerProvider.notifier).mark(
      serverId,
      containerName,
      [
        for (final access in view.others)
          if (!access.addresses.any(taken.contains)) access.clientId,
      ],
    );
  }

  /// The responder changes and the interface does not, so the tunnel stays.
  Future<Result<void>> _layResponder(
    Future<ContainerConfig> Function(
      SshSession session,
      ContainerConfig container,
      DockerContainer docker,
    )
    action,
  ) async {
    final server = _server();
    final container = server?.tunnelContainerNamed(containerName);
    final docker = container?.container;
    if (server == null || container == null || docker == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }

    final held = ref.keepAlive();
    state = const AsyncLoading<ObfuscationView>();
    try {
      final laid = await withServerSession(
        ref,
        server,
        (session) => action(session, container, docker),
      );
      return await ref
          .read(serversControllerProvider.notifier)
          .replace(server.withContainer(laid));
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    } finally {
      held.close();
      if (ref.mounted) ref.invalidateSelf();
    }
  }

  Future<ObfuscationView> _load() async {
    final server = _server();
    final container = server?.tunnelContainerNamed(containerName);
    final docker = container?.container;
    if (server == null ||
        container == null ||
        docker == null ||
        docker.protocol != VpnProtocol.awg) {
      throw const ConfigFailure(ConfigFailureReason.missing);
    }

    return withServerSession(ref, server, (session) async {
      final current = await readServerObfuscation(
        session: session,
        container: docker,
      );
      final previous = await readPreviousObfuscation(
        session: session,
        container: docker,
      );
      final accesses = await readAccesses(
        session: session,
        containers: [container],
        now: DateTime.now(),
      );
      final prepared = await readPreparedObfuscation(
        session: session,
        container: docker,
      );

      return ObfuscationView(
        container: container,
        docker: docker,
        current: current,
        previous: previous,
        accesses: accesses[containerName] ?? const [],
        ownClientId: clientIdOf(container.protocolConfig),
        prepared: prepared,
        takers: prepared == null
            ? const {}
            : await readObfuscationTakers(session: session, container: docker),
      );
    });
  }

  Server? _server() =>
      ref.read(serversControllerProvider).value?.servers.withId(serverId);
}
