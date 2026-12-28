import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/config/multihop_codec.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/install/clients_table.dart';
import '../../data/install/multihop_chain.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/multihop.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import 'chain_stay_card.dart';
import 'servers_providers.dart';

part 'multihop_providers.g.dart';

/// The entries whose chain the last rotation of an exit could not be carried
/// over to: they dial a set that no longer exists. Kept until seen.
@Riverpod(keepAlive: true)
class ChainsLeftBehind extends _$ChainsLeftBehind {
  @override
  List<String> build() => const [];

  void record(List<String> entries) => state = entries;

  void clear() => state = const [];
}

typedef ChainCandidate = ({Server server, ContainerConfig container});

@immutable
final class MultihopView {
  const MultihopView({
    required this.server,
    required this.container,
    required this.candidates,
    this.link,
    this.exit,
    this.exitServer,
    this.accesses = const [],
    this.state = ServerPatchState.absent,
    this.health = MultihopLinkHealth.down,
    this.exitHalf = MultihopExitHalf.unknown,
  });

  final Server server;
  final ContainerConfig container;

  final List<ChainCandidate> candidates;

  /// Null for XRay, which keeps nothing on either server.
  final MultihopLink? link;

  final MultihopExit? exit;

  /// Null when the exit has been removed since.
  final Server? exitServer;

  final List<ServerClient> accesses;

  final ServerPatchState state;
  final MultihopLinkHealth health;
  final MultihopExitHalf exitHalf;

  bool get isChained => exit != null;

  bool get isXray => container.container?.protocol == VpnProtocol.xray;

  List<String> get chosen => link?.addresses ?? const [];

  ChainStay get stay => link?.stay ?? ChainStay.none;

  String? get ownAddress => readString(
    container.protocolConfig.client,
    ConfigKeys.clientIp,
  )?.split(',').first.split('/').first.trim();
}

/// Never cached across screens: the answer rests on two servers.
@riverpod
class MultihopController extends _$MultihopController {
  @override
  Future<MultihopView> build(String serverId, String containerName) => _load();

  Future<void> refresh() async {
    state = const AsyncLoading<MultihopView>();
    state = await AsyncValue.guard(_load);
  }

  /// For XRay only a record field. For the WireGuard family an access on the
  /// exit, then a patch on the entry.
  Future<Result<void>> enable(
    ChainCandidate exit,
    List<String> addresses, {
    List<String> stayCountries = const [],
    List<String> staySubnets = const [],
  }) async {
    final view = state.value;
    if (view == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    if (view.isXray) {
      return _write(
        view.container.copyWith(
          multihopExit: MultihopExit(
            serverId: exit.server.id,
            container: exit.container.containerName,
          ),
        ),
      );
    }

    return _run(view, (entry) async {
      final stay = await _stayOf(ChainStay.none, stayCountries, staySubnets);
      final link = await withServerSession(ref, exit.server, (session) async {
        return enableChain(
          entry,
          (session: session, server: exit.server, container: exit.container),
          addresses: addresses,
          now: DateTime.now(),
          stay: stay,
        );
      });
      return view.container.withPatch(
        ServerPatchId.multihop,
        encodeMultihop(link),
      );
    });
  }

  /// The warning means the entry is clean but the access is still on the exit.
  Future<Result<MultihopRemoval>> disable() async {
    final view = state.value;
    if (view == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    if (view.isXray) {
      final written = await _write(
        view.container.copyWith(clearMultihopExit: true),
      );
      return switch (written) {
        Success() => const Result.success(MultihopRemoval.done),
        Failure(:final failure) => Result.failure(failure),
      };
    }

    final exit = view.exitServer;
    var removal = MultihopRemoval.exitStillHoldsAccess;
    final written = await _run(view, (entry) async {
      removal = exit == null
          ? await disableChain(entry, null)
          : await withServerSession(
              ref,
              exit,
              (session) => disableChain(entry, _endOn(session, exit, view)),
            );
      return view.container.withoutPatch(ServerPatchId.multihop);
    });
    return switch (written) {
      Success() => Result.success(removal),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  /// The link is not touched, so no other session drops.
  Future<Result<void>> setScope(
    List<String> addresses, {
    required List<String> stayCountries,
    required List<String> staySubnets,
  }) async {
    final view = state.value;
    if (view == null || view.isXray) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    return _run(view, (entry) async {
      final link = await setChainScope(
        entry,
        addresses,
        stay: await _stayOf(
          view.link?.stay ?? ChainStay.none,
          stayCountries,
          staySubnets,
        ),
      );
      return view.container.withPatch(
        ServerPatchId.multihop,
        encodeMultihop(link),
      );
    });
  }

  Future<ChainStay> _stayOf(
    ChainStay current,
    List<String> countries,
    List<String> subnets,
  ) => readChainStay(
    ref.read(geoTablesStoreProvider),
    current,
    countries: countries,
    subnets: subnets,
  );

  /// Held alive past the screen: half of it is on a server already.
  Future<Result<void>> _run(
    MultihopView view,
    Future<ContainerConfig> Function(ChainEnd entry) action,
  ) async {
    final held = ref.keepAlive();
    state = const AsyncLoading<MultihopView>();
    try {
      final updated = await withServerSession(
        ref,
        view.server,
        (session) => action(_endOn(session, view.server, view)),
      );
      return await _write(updated);
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    } finally {
      held.close();
      if (ref.mounted) ref.invalidateSelf();
    }
  }

  ChainEnd _endOn(SshSession session, Server server, MultihopView view) => (
    session: session,
    server: server,
    container: server.id == view.server.id
        ? view.container
        : server.tunnelContainerNamed(view.exit?.container ?? '') ??
              view.container,
  );

  Future<Result<void>> _write(ContainerConfig container) async {
    final servers = ref.read(serversControllerProvider).value?.servers;
    final server = servers?.withId(serverId);
    if (server == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    final saved = await ref
        .read(serversControllerProvider.notifier)
        .replace(server.withContainer(container));
    if (ref.mounted) ref.invalidateSelf();
    return saved;
  }

  Future<MultihopView> _load() async {
    final opened = ref.watch(tunnelContainerProvider(serverId, containerName));
    if (opened == null) {
      throw const ConfigFailure(ConfigFailureReason.missing);
    }
    final (:server, :container) = opened;
    final servers = ref.watch(serversControllerProvider).value?.servers ?? [];
    final link = decodeMultihop(
      container.settingsOfPatch(ServerPatchId.multihop),
    );
    final exit = container.multihopExit ?? link?.exit;
    final exitServer = servers.withId(exit?.serverId);

    final view = MultihopView(
      server: server,
      container: container,
      candidates: exitCandidatesOf(servers, server, container),
      link: link,
      exit: exit,
      exitServer: exitServer,
    );
    if (view.isXray || server.credentials == null) return view;

    return withServerSession(ref, server, (session) async {
      final entry = _endOn(session, server, view);
      final accesses = await readClients(
        session: session,
        container: container.container ?? DockerContainer.awg2,
        now: DateTime.now(),
      );
      if (link == null || exitServer == null) {
        final probe = await probeChain(entry, null, now: DateTime.now());
        return view.copyWith(accesses: accesses, probe: probe);
      }
      final probe = await withServerSession(
        ref,
        exitServer,
        (exitSession) => probeChain(
          entry,
          _endOn(exitSession, exitServer, view),
          now: DateTime.now(),
        ),
      );
      return view.copyWith(accesses: accesses, probe: probe);
    });
  }
}

extension on MultihopView {
  MultihopView copyWith({List<ServerClient>? accesses, MultihopProbe? probe}) =>
      MultihopView(
        server: server,
        container: container,
        candidates: candidates,
        link: link,
        exit: exit,
        exitServer: exitServer,
        accesses: accesses ?? this.accesses,
        state: probe?.state ?? state,
        health: probe?.health ?? health,
        exitHalf: probe?.exitHalf ?? exitHalf,
      );
}

/// Excludes its own server and servers without SSH. Protocols are not mixed.
List<ChainCandidate> exitCandidatesOf(
  List<Server> servers,
  Server entry,
  ContainerConfig container,
) {
  final protocol = container.container?.protocol;
  if (protocol == null) return const [];

  return [
    for (final server in servers)
      if (server.id != entry.id && server.credentials != null)
        for (final candidate in server.tunnelContainers)
          if (candidate.isConnectable && _fits(protocol, candidate))
            (server: server, container: candidate),
  ];
}

bool _fits(VpnProtocol entry, ContainerConfig candidate) {
  final exit = candidate.container?.protocol;
  if (exit == null) return false;
  return switch (entry) {
    VpnProtocol.awg || VpnProtocol.wireGuard =>
      exit == VpnProtocol.awg || exit == VpnProtocol.wireGuard,
    VpnProtocol.xray => exit == VpnProtocol.xray,
    VpnProtocol.ssXray ||
    VpnProtocol.ikev2 ||
    VpnProtocol.openVpn ||
    VpnProtocol.local => false,
  };
}

/// The WireGuard family needs the `amneziawg-go` image, which raises the second
/// interface.
List<ContainerConfig> chainEntrancesOf(Server server) => [
  for (final container in server.tunnelContainers)
    if (container.isConnectable)
      if (container.container case final DockerContainer docker)
        if (docker == DockerContainer.awg2 ||
            docker == DockerContainer.awgAlt ||
            docker == DockerContainer.xray)
          container,
];
