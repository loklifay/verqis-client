import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/parallel.dart';
import '../../core/result.dart';
import '../../data/config/multihop_codec.dart';
import '../../data/config/port_forwarding_codec.dart';
import '../../data/install/clients_table.dart';
import '../../data/install/container_scan.dart';
import '../../data/install/multihop_chain.dart';
import '../../data/install/device_directory.dart';
import '../../data/install/patches/access_limits_patch.dart';
import '../../data/install/patches/marked_access_limits.dart';
import '../../data/install/patches/isolation_patch.dart';
import '../../data/install/patches/key_expiry_patch.dart';
import '../../data/install/server_patch.dart';
import '../../data/install/tunnel_ipv6.dart';
import '../../data/install/wireguard_configurator.dart';
import '../../data/install/wireguard_keys.dart';
import '../../data/share/issued_configs.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/access_limit.dart';
import '../../domain/server/device_names.dart';
import '../../domain/server/server.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/server_patch.dart';
import '../home/connection_providers.dart';
import '../servers/server_patches_providers.dart';
import '../servers/servers_providers.dart';
import 'share_providers.dart';

part 'clients_providers.g.dart';

const AppLogger _logger = AppLogger('clients');

@immutable
final class ClientsView {
  const ClientsView({
    required this.clients,
    required this.names,
    required this.hasResolver,
    this.ceiling,
    this.expiry = emptyKeyExpiryStatus,
    this.limits = emptyAccessLimitsStatus,
    this.limitsRefused,
    this.expiryRefused,
    this.countsByMark = false,
    this.revoking = const {},
    this.settling = const {},
  });

  final List<ServerClient> clients;

  /// Server-wide: the resolver and its zone are one for every container.
  final DeviceNames names;

  /// Whether the server runs AmneziaDNS. Without it the names resolve nowhere.
  final bool hasResolver;

  /// Whether anything still acts on the deadlines. Empty on a container with
  /// none.
  final KeyExpiryStatus expiry;

  /// Empty on a container with no limits.
  final AccessLimitsStatus limits;

  /// What somebody chose. [AccessLimitsStatus.ceiling] is what the server shapes by.
  final int? ceiling;

  /// Null while the table and the server agree, and when the server cannot
  /// explain the difference.
  final PatchFailureReason? limitsRefused;

  final PatchFailureReason? expiryRefused;

  /// XRay holds an exhausted access by its mark: the client never leaves the
  /// inbound.
  final bool countsByMark;

  /// Asked to go and still on the server: the card stays until the write lands.
  final Set<String> revoking;

  /// Written down and on the way to the server, so no disagreement yet.
  final Set<String> settling;

  /// Null while nothing on the server has counted it.
  AccessUsage? usageOf(ServerClient client) => limits.usage[client.clientId];

  /// Also true when a mark holds it and [ServerClient.sweptOff] cannot say so.
  bool isExhausted(ServerClient client) =>
      usageOf(client)?.exhaustedAt != null && (client.sweptOff || countsByMark);

  bool isLimited(ServerClient client) => switch (client.limit) {
    _ when settling.contains(client.clientId) => true,
    final AccessLimit limit => limits.known[client.clientId]?.limit == limit,
    null => true,
  };

  /// Compared to the second, the unit the server's schedule counts in.
  bool isScheduled(ServerClient client) => switch (client.expiresAt) {
    _ when settling.contains(client.clientId) => true,
    final DateTime deadline =>
      _seconds(expiry.scheduled[client.clientId]) == _seconds(deadline),
    null => true,
  };

  /// Those the server does not hold as written down, or out of quota. An access
  /// on its way to the server, or off it, is not judged.
  List<ServerClient> get needingAttention => [
    for (final client in clients)
      if (!revoking.contains(client.clientId) &&
          !settling.contains(client.clientId) &&
          (!isScheduled(client) ||
              !isLimited(client) ||
              client.limit != null && isExhausted(client)))
        client,
  ];

  /// Null within [_clockTolerance]: the sweep runs on a tick of its own, so a
  /// smaller drift moves no deadline anyone would notice.
  Duration? get serverClockDrift => switch (expiry.clockSkew) {
    final Duration skew when skew.abs() > _clockTolerance => skew,
    _ => null,
  };

  static const Duration _clockTolerance = Duration(hours: 1);

  /// A ceiling nobody chose is held by definition.
  bool get isCeilingHeld => ceiling == null || limits.ceiling == ceiling;

  bool get holdsLimits => isCeilingHeld && clients.every(isLimited);

  bool get holdsDeadlines => clients.every(isScheduled);

  ClientsView withRefusals({
    required PatchFailureReason? limits,
    required PatchFailureReason? expiry,
  }) => ClientsView(
    clients: clients,
    names: names,
    hasResolver: hasResolver,
    ceiling: ceiling,
    expiry: this.expiry,
    limits: this.limits,
    limitsRefused: limits,
    expiryRefused: expiry,
    countsByMark: countsByMark,
    revoking: revoking,
    settling: settling,
  );

  ClientsView withUnderWay({
    required Set<String> revoking,
    required Set<String> settling,
  }) => ClientsView(
    clients: clients,
    names: names,
    hasResolver: hasResolver,
    ceiling: ceiling,
    expiry: expiry,
    limits: limits,
    limitsRefused: limitsRefused,
    expiryRefused: expiryRefused,
    countsByMark: countsByMark,
    revoking: {
      for (final client in clients)
        if (revoking.contains(client.clientId)) client.clientId,
    },
    settling: {...settling},
  );

  static int? _seconds(DateTime? at) =>
      at == null ? null : at.millisecondsSinceEpoch ~/ 1000;
}

/// How many moved off the container's key, and the first refusal among the rest.
typedef RenewedKeys = ({int renewed, AppFailure? failure});

/// This device, or an access whose file is kept here to hand over again. A
/// chain link is left to a rebuilt chain, whose config lives on the entry.
bool canRenewKey(
  ServerClient client, {
  required bool isOwn,
  required bool stored,
}) =>
    client.sharesPresharedKey &&
    !client.raw.containsKey(multihopEntryKey) &&
    (isOwn || stored);

/// Not an access the chain of [container] carries: it takes over IPv4 alone
/// and refuses the second family.
bool canAddIpv6(
  ServerClient client, {
  required ContainerConfig container,
  required bool isOwn,
  required bool stored,
}) {
  final held = client.heldAddresses;
  final chain = decodeMultihop(
    container.settingsOfPatch(ServerPatchId.multihop),
  );
  return container.hasPatch(ServerPatchId.ipv6) &&
      held.isNotEmpty &&
      !held.any(_isIpv6) &&
      !client.raw.containsKey(multihopEntryKey) &&
      !(chain?.addresses.any(held.contains) ?? false) &&
      (isOwn || stored);
}

bool _isIpv6(String address) => address.contains(':');

/// An access whose two halves are about to change together.
@immutable
final class _AccessHalf {
  const _AccessHalf({
    required this.server,
    required this.config,
    required this.container,
    required this.access,
    required this.own,
    required this.stored,
  });

  final Server server;
  final ContainerConfig config;
  final DockerContainer container;
  final IssuedAccess access;

  final bool own;

  /// The file kept here for another device.
  final ContainerConfig? stored;

  /// Whether the half beside the server's can be written from here at all.
  bool get isHeld => own || stored != null;
}

/// A cache the list of accesses fills, borrowed to refuse a taken name. Empty
/// until that list has been opened once.
@Riverpod(keepAlive: true)
class KnownDeviceNames extends _$KnownDeviceNames {
  @override
  Map<String, DeviceNames> build() => const {};

  DeviceNames of(String serverId) => state[serverId] ?? DeviceNames.empty;

  void remember(String serverId, DeviceNames names) =>
      state = {...state, serverId: names};
}

/// What each list read last, shown only to read while it is read again.
@Riverpod(keepAlive: true)
class LastClientsViews extends _$LastClientsViews {
  @override
  Map<(String, String), ClientsView> build() => const {};

  void remember(String serverId, String containerName, ClientsView view) =>
      state = {...state, (serverId, containerName): view};
}

/// Read afresh on every opening: the original client edits the same file.
/// Writes go one at a time, as each rewrites the same files.
@riverpod
class ClientsController extends _$ClientsController {
  @override
  Future<ClientsView> build(String serverId, String containerName) async =>
      _shown(await _run());

  /// After whatever is being written, which would otherwise land over it.
  Future<void> refresh() => _serially(() async {
    state = const AsyncLoading<ClientsView>();
    final read = await AsyncValue.guard(_run);
    if (ref.mounted) state = read.whenData(_shown);
  });

  Future<Result<void>> rename(
    String clientId,
    String name, {
    String? deviceName,
  }) => _mutate(
    (session, container) => renameClient(
      session: session,
      container: container,
      clientId: clientId,
      name: name,
      deviceName: deviceName,
    ),
  );

  Future<Result<void>> setIcon(String clientId, ChosenIcon icon) => _mutate(
    (session, container) => setClientIcon(
      session: session,
      container: container,
      clientId: clientId,
      icon: icon,
    ),
  );

  /// Nothing on the server has to be told: the peer is already out of the
  /// container.
  Future<Result<void>> setPaused(String clientId, {required bool paused}) {
    final settings = _config(_server())?.protocolConfig.server ?? const {};
    return _mutate(
      (session, container) => setClientPaused(
        session: session,
        container: container,
        clientId: clientId,
        paused: paused,
        serverSettings: settings,
      ),
    );
  }

  /// Also brings back an access already swept off: extending a passed deadline
  /// is why the peer is commented out rather than deleted.
  Future<Result<void>> setExpiry(String clientId, DateTime? expiresAt) =>
      _bound(
        clientId,
        write: (session, container) async {
          await setClientExpiry(
            session: session,
            container: container,
            clientId: clientId,
            expiresAt: expiresAt,
          );
          return _sweptOff(clientId) &&
              !_paused(clientId) &&
              (expiresAt == null || expiresAt.isAfter(DateTime.now()));
        },
        tell: (patches) => patches.setKeyExpiry(containerName, _deadlines()),
      );

  /// [change] starts from the limit on the server, which another change may
  /// have moved since the screen was drawn. Also brings back an access the
  /// counting took away.
  Future<Result<void>> changeLimit(
    String clientId,
    AccessLimit Function(AccessLimit held) change,
  ) {
    final config = _config(_server());
    return _bound(
      clientId,
      byMark: config != null && _countsByMark(config),
      write: (session, container) async {
        final table = await changeClientLimit(
          session: session,
          container: container,
          clientId: clientId,
          change: change,
        );
        return _returns(clientId, table);
      },
      tell: (patches) => patches.setAccessLimits(containerName, _limits()),
    );
  }

  /// [write] answers whether to put back a peer the enforcement already took
  /// away. [byMark] releases its mark instead, the client never having left
  /// the inbound.
  Future<Result<void>> _bound(
    String clientId, {
    bool byMark = false,
    required Future<bool> Function(
      SshSession session,
      DockerContainer container,
    )
    write,
    required Future<Result<void>> Function(ServerPatchesController patches)
    tell,
  }) => keepingAlive(ref, () async {
    final settings = _config(_server())?.protocolConfig.server ?? const {};
    _settling.add(clientId);

    final written = await _mutate((session, container) async {
      final restore = await write(session, container);
      if (restore && byMark) {
        await MarkedAccessLimits.release(
          session: session,
          container: container.wireName,
          clientId: clientId,
        );
      } else if (restore) {
        await restoreClient(
          session: session,
          container: container,
          clientId: clientId,
          serverSettings: settings,
        );
      }
    });

    if (written case Failure()) {
      _settling.remove(clientId);
      return written;
    }

    final told = await withServerPatches(ref, serverId, tell);
    _settling.remove(clientId);
    await _askEnforcement();
    return told;
  });

  /// Accesses with limits of their own keep them: the ceiling is shared, not a
  /// replacement.
  Future<Result<void>> setContainerCeiling(int? rateKbits) =>
      keepingAlive(ref, () async {
        final told = await withServerPatches(
          ref,
          serverId,
          (patches) => patches.setAccessLimits(
            containerName,
            _limits(),
            ceiling: (kbits: rateKbits),
          ),
        );
        await _askEnforcement();
        return told;
      });

  /// Assumed when the server cannot say: the owner is asked once too often
  /// rather than cut off without a word.
  Future<bool> firstLimitRestarts() async {
    final server = _server();
    final config = _config(server);
    if (server == null || config == null || !_countsByMark(config)) {
      return false;
    }
    final docker = config.container;
    if (docker == null) return false;
    try {
      return await withServerSession(
        ref,
        server,
        (session) => MarkedAccessLimits.restarts(
          session: session,
          container: docker.wireName,
        ),
      );
    } on AppFailure catch (failure) {
      _logger.failure('reading how $containerName routes its marks', failure);
      return true;
    }
  }

  /// The patch is written whole, so one press restores every unheld limit and
  /// fetches `tc` where the container had none.
  Future<Result<void>> reapplyLimits() => keepingAlive(ref, () async {
    final told = await withServerPatches(
      ref,
      serverId,
      (patches) => patches.setAccessLimits(containerName, _limits()),
    );
    await _askEnforcement();
    return told;
  });

  /// Without [hour] the sweep keeps the one it has.
  Future<Result<void>> reapplyExpiry({int? hour}) =>
      keepingAlive(ref, () async {
        final told = await withServerPatches(
          ref,
          serverId,
          (patches) =>
              patches.setKeyExpiry(containerName, _deadlines(), hour: hour),
        );
        await _askEnforcement();
        return told;
      });

  /// Without this second read every new condition is drawn as one the server
  /// never heard of. Also asked after a refusal: a half-failed patch is removed
  /// whole.
  Future<void> _askEnforcement() async {
    if (!ref.mounted) return;

    final view = state.value;
    final server = _server();
    final config = _config(server);
    if (view == null || server == null || config == null) return;

    try {
      state = AsyncData(
        await withServerSession(ref, server, (session) async {
          final held = ClientsView(
            clients: view.clients,
            names: view.names,
            hasResolver: view.hasResolver,
            ceiling: _ceiling(),
            expiry: await _sweeping(session, config, view.clients),
            limits: await _counting(session, config, view.clients),
            countsByMark: _countsByMark(config),
          );
          return _shown(await _withRefusals(session, config, held));
        }),
      );
    } on AppFailure catch (failure) {
      _logger.failure('rereading what $containerName enforces', failure);
      if (ref.mounted) state = AsyncData(_marked(view));
    }
  }

  int? _ceiling() {
    final config = _config(_server());
    if (config == null) return null;
    return decodeContainerCeiling(
      config.settingsOfPatch(ServerPatchId.accessLimits),
    );
  }

  /// Only when the new limit leaves room, or it would be taken away again within
  /// five minutes. A pause outranks it: held by hand, let back by hand.
  bool _returns(String clientId, List<ServerClient> table) {
    final view = state.value;
    final client = _client(clientId);
    if (view == null || client == null || !view.isExhausted(client)) {
      return false;
    }
    if (_paused(clientId)) return false;
    final usage = view.limits.usage[clientId];
    if (usage == null) return false;
    return table.every(
      (entry) =>
          entry.clientId != clientId ||
          usage.usedBytes < (entry.limit?.quotaBytes ?? double.infinity),
    );
  }

  /// Derived from the table, so two writes touching one of them cannot drift.
  Map<String, AccessLimitEntry> _limits() =>
      _limitsOf(state.value?.clients ?? const <ServerClient>[]);

  Map<String, AccessLimitEntry> _limitsOf(List<ServerClient> clients) => {
    for (final client in clients)
      if (client.limit case final AccessLimit limit when !limit.isEmpty)
        client.clientId: (limit: limit, addresses: client.heldAddresses),
  };

  /// Otherwise a line naming a gone peer is counted for as long as the container
  /// lives.
  Future<Result<void>> _dropLimits(Set<String> clientIds) async {
    final config = _config(_server());
    if (config == null) return const Result.success(null);
    final limited = decodeAccessLimits(
      config.settingsOfPatch(ServerPatchId.accessLimits),
    );
    if (!limited.keys.any(clientIds.contains)) {
      return const Result.success(null);
    }

    return withServerPatches(
      ref,
      serverId,
      (patches) => patches.setAccessLimits(containerName, _limits()),
    );
  }

  /// Derived from the table, so two writes touching one of them cannot drift.
  Map<String, DateTime> _deadlines() =>
      _deadlinesOf(state.value?.clients ?? const <ServerClient>[]);

  Map<String, DateTime> _deadlinesOf(List<ServerClient> clients) => {
    for (final client in clients)
      if (client.expiresAt case final DateTime deadline)
        client.clientId: deadline,
  };

  ServerClient? _client(String clientId) {
    for (final client in state.value?.clients ?? const <ServerClient>[]) {
      if (client.clientId == clientId) return client;
    }
    return null;
  }

  static bool _countsByMark(ContainerConfig config) =>
      switch (config.container) {
        final DockerContainer docker => AccessLimitsPatch.countsByMark(docker),
        null => false,
      };

  bool _sweptOff(String clientId) {
    for (final client in state.value?.clients ?? const <ServerClient>[]) {
      if (client.clientId == clientId) return client.sweptOff;
    }
    return false;
  }

  bool _paused(String clientId) {
    for (final client in state.value?.clients ?? const <ServerClient>[]) {
      if (client.clientId == clientId) return client.paused;
    }
    return false;
  }

  /// Otherwise the server looks for a gone peer for as long as the container
  /// lives.
  Future<Result<void>> _dropDeadlines(Set<String> clientIds) async {
    final config = _config(_server());
    if (config == null) return const Result.success(null);
    final scheduled = decodeKeyExpiryDeadlines(
      config.settingsOfPatch(ServerPatchId.keyExpiry),
    );
    if (!scheduled.keys.any(clientIds.contains)) {
      return const Result.success(null);
    }

    return withServerPatches(
      ref,
      serverId,
      (patches) => patches.setKeyExpiry(containerName, _deadlines()),
    );
  }

  /// Asked for and not yet written. Joins the next batch.
  final Set<String> _queued = {};

  /// [_queued] and the batch on its way to the server.
  final Set<String> _revoking = {};

  /// Limits and deadlines on their way to the server, an access once a write.
  final List<String> _settling = [];

  Future<Result<void>>? _nextBatch;

  /// Every access asked for while the previous write runs goes in one batch:
  /// one rewrite of each file, one restart, one read back.
  Future<Result<void>> revoke(String clientId) {
    _queued.add(clientId);
    _revoking.add(clientId);
    if (state.value case final ClientsView view) {
      state = AsyncData(_marked(view));
    }
    return _nextBatch ??= _serially(_revokeQueued);
  }

  /// A rule left behind would apply to whoever gets the address next. The
  /// ports go first, and one that will not close keeps the access.
  Future<Result<void>> _revokeQueued() async {
    final clientIds = {..._queued};
    _queued.clear();
    _nextBatch = null;
    try {
      final List<String> addresses;
      switch (await _addressesHeldBy(clientIds)) {
        case Success(:final value):
          addresses = value;
        case Failure(:final failure):
          return Result.failure(failure);
      }
      if (await _closePorts(addresses) case final Failure<void> refused) {
        return refused;
      }
      final written = await _write(
        (session, container) => revokeClients(
          session: session,
          container: container,
          clientIds: clientIds,
        ),
      );
      if (written case Failure()) return written;
      final conditions = [
        await _dropIsolation(addresses),
        await _dropDeadlines(clientIds),
        await _dropLimits(clientIds),
      ];
      await ref.read(issuedConfigsControllerProvider.notifier).forget([
        for (final clientId in clientIds)
          IssuedAccess(
            serverId: serverId,
            containerName: containerName,
            clientId: clientId,
          ),
      ]);
      return conditions.whereType<Failure<void>>().firstOrNull ??
          const Result.success(null);
    } finally {
      _revoking.removeAll(clientIds);
      if (ref.mounted) {
        if (state.value case final ClientsView view) {
          state = AsyncData(_marked(view));
        }
      }
    }
  }

  Future<Result<void>> renewPresharedKey(String clientId) async =>
      switch ((await renewPresharedKeys([clientId])).failure) {
        final AppFailure failure => Result.failure(failure),
        null => const Result.success(null),
      };

  /// One access at a time, each with its own way back: a refusal leaves that
  /// access on the shared key and the rest still move. This device's session
  /// stands down once for the whole set.
  Future<RenewedKeys> renewPresharedKeys(List<String> clientIds) =>
      _serially(() => _renewPresharedKeys(clientIds));

  Future<RenewedKeys> _renewPresharedKeys(List<String> clientIds) async {
    final server = _server();
    final config = _config(server);
    final container = config?.container;
    if (server == null || config == null || container == null) {
      return (
        renewed: 0,
        failure: const ConfigFailure(ConfigFailureReason.missing),
      );
    }
    final ownId = clientIdOf(config.protocolConfig);
    final issued = await ref.read(issuedConfigsControllerProvider.future);

    final result = await _standingDown(
      server,
      ownAccess: clientIds.contains(ownId),
      () async {
        var renewed = 0;
        AppFailure? failure;
        for (final clientId in clientIds) {
          final result = await _renewOne(
            _AccessHalf(
              server: server,
              config: config,
              container: container,
              access: _accessOf(clientId),
              own: clientId == ownId,
              stored: issued[_accessOf(clientId)],
            ),
          );
          switch (result) {
            case Success():
              renewed++;
            case Failure(failure: final refused):
              failure ??= refused;
          }
        }
        return Success((renewed: renewed, failure: failure));
      },
    );
    return switch (result) {
      Success(:final value) => value,
      Failure(:final failure) => (renewed: 0, failure: failure),
    };
  }

  /// Gives the access an IPv6 address beside the one it has. Its limits and
  /// its isolation are then told of the address, since both name addresses.
  Future<Result<void>> addIpv6(String clientId) =>
      _serially(() => _addIpv6(clientId));

  Future<Result<void>> _addIpv6(String clientId) async {
    final server = _server();
    final config = _config(server);
    final container = config?.container;
    if (server == null || config == null || container == null) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    final issued = await ref.read(issuedConfigsControllerProvider.future);
    final access = _accessOf(clientId);
    final half = _AccessHalf(
      server: server,
      config: config,
      container: container,
      access: access,
      own: clientId == clientIdOf(config.protocolConfig),
      stored: issued[access],
    );
    final added = await _standingDown(
      server,
      ownAccess: half.own,
      () => _addIpv6To(half),
    );
    if (added case Failure()) return added;
    return _tellOfAddresses(clientId);
  }

  Future<Result<void>> _addIpv6To(_AccessHalf half) async {
    if (!half.isHeld) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    final clientId = half.access.clientId;
    try {
      final (:address, :previous) = await withServerSession(ref, half.server, (
        session,
      ) async {
        final serverAddress = await serverTunnelIpv6(
          session: session,
          container: half.container,
        );
        if (serverAddress == null) {
          throw const PatchFailure(PatchFailureReason.tunnelLacksIpv6);
        }
        return addClientIpv6(
          session: session,
          container: half.container,
          clientId: clientId,
          serverAddress: serverAddress,
        );
      });
      return await _writeHalf(
        half,
        (config) => withClientIpv6(config, address),
        putBack: () async {
          if (previous == null) return;
          await withServerSession(
            ref,
            half.server,
            (session) => restoreClientAllowedIps(
              session: session,
              container: half.container,
              clientId: clientId,
              allowedIps: previous,
            ),
          );
        },
      );
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    }
  }

  Future<Result<void>> _tellOfAddresses(String clientId) async {
    if (state case AsyncError(:final AppFailure error)) {
      return Result.failure(error);
    }
    final client = _client(clientId);
    if (client == null) return const Result.success(null);

    final isolated = await reapplyIsolation(client);
    if (client.limit?.rateKbits == null) return isolated;
    final limited = await reapplyLimits();
    return isolated is Failure<void> ? isolated : limited;
  }

  /// Lays the isolation down again, with every address [client] has now.
  /// Nothing where the access is not isolated.
  Future<Result<void>> reapplyIsolation(ServerClient client) async {
    final isolated = decodeIsolatedAddresses(
      _config(_server())?.settingsOfPatch(ServerPatchId.isolation) ?? const {},
    );
    final held = client.heldAddresses;
    if (!held.any(isolated.contains)) return const Result.success(null);
    return withServerPatches(
      ref,
      serverId,
      (patches) =>
          patches.setIsolatedAddresses(containerName, {...isolated, ...held}),
    );
  }

  IssuedAccess _accessOf(String clientId) => IssuedAccess(
    serverId: serverId,
    containerName: containerName,
    clientId: clientId,
  );

  /// Runs [work], with this device's session down where it [ownAccess]
  /// rewrites the config that session is on, and reads the list again.
  Future<Result<T>> _standingDown<T>(
    Server server,
    Future<Result<T>> Function() work, {
    required bool ownAccess,
  }) async {
    var resume = false;
    if (ownAccess) {
      switch (await ref
          .read(connectionStateControllerProvider.notifier)
          .standDownFor(server.id)) {
        case Success(:final value):
          resume = value;
        case Failure(:final failure):
          return Result.failure(failure);
      }
    }
    try {
      return await work();
    } finally {
      if (resume) {
        await ref.read(connectionStateControllerProvider.notifier).connect();
      }
      final read = await AsyncValue.guard(_run);
      if (ref.mounted) state = read.whenData(_shown);
    }
  }

  Future<Result<void>> _renewOne(_AccessHalf half) async {
    if (!half.isHeld) {
      return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
    }
    Future<String> give(String key) => withServerSession(
      ref,
      half.server,
      (session) => setClientPresharedKey(
        session: session,
        container: half.container,
        clientId: half.access.clientId,
        presharedKey: key,
      ),
    );

    try {
      final key = generatePresharedKey();
      final previous = await give(key);
      return await _writeHalf(
        half,
        (config) => withClientPresharedKey(config, key),
        putBack: () => give(previous),
      );
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    }
  }

  /// The server went first, and [putBack] returns its half when the matching
  /// one cannot be written: this device's config, or the file kept here for
  /// another device, which then waits to be handed over again.
  Future<Result<void>> _writeHalf(
    _AccessHalf half,
    ProtocolConfig Function(ProtocolConfig config) change, {
    required Future<void> Function() putBack,
  }) async {
    final _AccessHalf(:server, :config, :access, :stored) = half;
    ContainerConfig changed(ContainerConfig held) =>
        held.copyWith(protocolConfig: change(held.protocolConfig));

    final written = switch (stored) {
      _ when half.own =>
        await ref
            .read(serversControllerProvider.notifier)
            .replace(server.withContainer(changed(config))),
      final ContainerConfig kept =>
        await ref
            .read(issuedConfigsControllerProvider.notifier)
            .replace(access, changed(kept)),
      null => const Result<void>.failure(
        ConfigFailure(ConfigFailureReason.missing),
      ),
    };
    if (written case Failure(:final failure)) {
      await putBack();
      return Result.failure(failure);
    }
    if (!half.own) {
      await ref.read(staleAccessesControllerProvider.notifier).add(access);
    }
    return const Result.success(null);
  }

  List<String> _addressesOf(String clientId) {
    for (final client in state.value?.clients ?? const <ServerClient>[]) {
      if (client.clientId == clientId) return client.addresses;
    }
    return const [];
  }

  /// Asks the server only where a patch may name an address.
  Future<Result<List<String>>> _addressesHeldBy(Set<String> clientIds) async {
    final shown = {for (final id in clientIds) ..._addressesOf(id)};
    final server = _server();
    final config = _config(server);
    final container = config?.container;
    if (server == null ||
        container == null ||
        config == null ||
        !(config.hasPatch(ServerPatchId.portForwarding) ||
            config.hasPatch(ServerPatchId.isolation))) {
      return Success([...shown]);
    }
    try {
      final held = await withServerSession(
        ref,
        server,
        (session) => addressesOfAccesses(
          session: session,
          container: container,
          clientIds: clientIds,
        ),
      );
      return Success([
        ...{...shown, ...held},
      ]);
    } on AppFailure catch (failure) {
      return Result.failure(failure);
    }
  }

  Future<Result<void>> _closePorts(List<String> addresses) async {
    final config = _config(_server());
    if (config == null ||
        !decodePortForwarding(
          config.settingsOfPatch(ServerPatchId.portForwarding),
        ).reaches(addresses)) {
      return const Result.success(null);
    }
    return withServerPatches(
      ref,
      serverId,
      (patches) => patches.closePorts(containerName, addresses),
    );
  }

  Future<Result<void>> _dropIsolation(List<String> addresses) async {
    final config = _config(_server());
    if (addresses.isEmpty || config == null) {
      return const Result.success(null);
    }

    final isolated = decodeIsolatedAddresses(
      config.settingsOfPatch(ServerPatchId.isolation),
    );
    final left = [
      for (final address in isolated)
        if (!addresses.contains(address)) address,
    ];
    if (left.length == isolated.length) return const Result.success(null);

    return withServerPatches(
      ref,
      serverId,
      (patches) => patches.setIsolatedAddresses(containerName, left),
    );
  }

  Future<void> _queue = Future<void>.value();

  /// The failure reaches the caller through the returned future. The queue
  /// only waits for the step to end.
  Future<T> _serially<T>(Future<T> Function() step) {
    final next = keepingAlive(ref, () => _queue.then((_) => step()));
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<Result<void>> _mutate(
    Future<void> Function(SshSession, DockerContainer) action,
  ) => _serially(() => _write(action));

  /// Keeps the accesses on screen while the write runs, and after one that
  /// failed: only a read that failed takes the list away.
  Future<Result<void>> _write(
    Future<void> Function(SshSession, DockerContainer) action,
  ) async {
    var written = false;
    try {
      final view = await _run((session, container) async {
        await action(session, container);
        written = true;
      });
      if (ref.mounted) state = AsyncData(_shown(view));
      return const Result.success(null);
    } on AppFailure catch (failure, stackTrace) {
      if (!written) return Result.failure(failure);
      if (ref.mounted) state = AsyncError(failure, stackTrace);
      return const Result.success(null);
    }
  }

  /// Remembered for the next opening, with the accesses on their way out.
  ClientsView _shown(ClientsView view) {
    if (ref.mounted) {
      ref
          .read(lastClientsViewsProvider.notifier)
          .remember(serverId, containerName, view);
    }
    return _marked(view);
  }

  ClientsView _marked(ClientsView view) =>
      view.withUnderWay(revoking: _revoking, settling: {..._settling});

  Future<ClientsView> _run([
    Future<void> Function(SshSession, DockerContainer)? action,
  ]) async {
    final server = _server();
    final config = _config(server);
    final container = config?.container;
    if (server == null || config == null || container == null) {
      throw const ConfigFailure(ConfigFailureReason.missing);
    }

    return withServerSession(ref, server, (session) async {
      if (action != null) await action(session, container);
      return _load(session, server, config, container);
    });
  }

  /// Writes the zone on every read, so a server nobody renamed anything on still
  /// gets its names. An unchanged zone file leaves the resolver alone.
  Future<ClientsView> _load(
    SshSession session,
    Server server,
    ContainerConfig config,
    DockerContainer container,
  ) async {
    final scan = await scanServer(session);
    requireRunning(scan, container);

    final devices = deviceContainersOf(server);
    final hasResolver = scan.hasAmneziaDns;
    final accesses = hasResolver
        ? await readAccessesNamingDevices(
            session: session,
            devices: devices,
            alsoRead: [config],
            now: DateTime.now(),
          )
        : await readAccesses(
            session: session,
            containers: [config, ...devices],
            now: DateTime.now(),
          );
    final onSubnet = <String, List<ServerClient>>{
      for (final device in devices)
        if (accesses[device.containerName] case final List<ServerClient> found)
          device.containerName: found,
    };

    final names = deviceNamesOf(onSubnet);
    ref.read(knownDeviceNamesProvider.notifier).remember(server.id, names);

    final clients = accesses[config.containerName] ?? const <ServerClient>[];
    final (expiry, limits) = await bothOf(
      _sweeping(session, config, clients),
      _counting(session, config, clients),
    );
    return _withRefusals(
      session,
      config,
      ClientsView(
        clients: clients,
        names: names,
        hasResolver: hasResolver,
        ceiling: decodeContainerCeiling(
          config.settingsOfPatch(ServerPatchId.accessLimits),
        ),
        expiry: expiry,
        limits: limits,
        countsByMark: _countsByMark(config),
      ),
    );
  }

  /// Asked only on a divergence, and never acted on: an open list does not change
  /// the machine.
  Future<ClientsView> _withRefusals(
    SshSession session,
    ContainerConfig config,
    ClientsView view,
  ) async {
    final docker = config.container;
    if (docker == null || (view.holdsLimits && view.holdsDeadlines)) {
      return view;
    }

    ServerPatchContext contextOf(Map<String, Object?> settings) =>
        ServerPatchContext(
          session: session,
          container: config,
          docker: docker,
          settings: settings,
        );

    return view.withRefusals(
      limits: view.holdsLimits
          ? null
          : await _refusalOf(
              const AccessLimitsPatch(),
              contextOf(
                encodeAccessLimits(
                  _limitsOf(view.clients),
                  ceiling: view.ceiling,
                ),
              ),
            ),
      expiry: view.holdsDeadlines
          ? null
          : await _refusalOf(
              const KeyExpiryPatch(),
              contextOf(encodeKeyExpiry(_deadlinesOf(view.clients))),
            ),
    );
  }

  /// A patch that cannot answer is not a patch that refuses.
  Future<PatchFailureReason?> _refusalOf(
    ServerPatch patch,
    ServerPatchContext context,
  ) async {
    try {
      return (await patch.precheck(context)).blocked;
    } on AppFailure catch (failure) {
      _logger.failure('asking $containerName what it refuses', failure);
      return null;
    }
  }

  /// Asked only where there is something to ask about.
  Future<KeyExpiryStatus> _sweeping(
    SshSession session,
    ContainerConfig config,
    List<ServerClient> clients,
  ) async {
    final container = config.container;
    if (container == null) return emptyKeyExpiryStatus;
    if (!config.hasPatch(ServerPatchId.keyExpiry) &&
        !clients.any((client) => client.expiresAt != null)) {
      return emptyKeyExpiryStatus;
    }
    return readKeyExpiry(session: session, container: container);
  }

  Future<AccessLimitsStatus> _counting(
    SshSession session,
    ContainerConfig config,
    List<ServerClient> clients,
  ) async {
    final container = config.container;
    if (container == null) return emptyAccessLimitsStatus;
    if (!config.hasPatch(ServerPatchId.accessLimits) &&
        !clients.any((client) => client.limit != null)) {
      return emptyAccessLimitsStatus;
    }
    return readAccessLimits(session: session, container: container);
  }

  Server? _server() =>
      ref.read(serversControllerProvider).value?.servers.withId(serverId);

  ContainerConfig? _config(Server? server) {
    for (final container in server?.containers ?? const <ContainerConfig>[]) {
      if (container.containerName == containerName) return container;
    }
    return null;
  }
}
