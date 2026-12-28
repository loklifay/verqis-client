import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/connection_endpoint.dart';
import '../../data/install/clients_table.dart';
import '../../data/install/issue_access.dart';
import '../../data/install/managed_rules_dns.dart';
import '../../data/install/obfuscation_handover.dart';
import '../../data/install/device_directory.dart';
import '../../data/install/patches/outbound_address_patch.dart';
import '../../data/install/xray_configurator.dart';
import '../../data/share/issued_configs.dart';
import '../../data/share/share_export.dart';
import '../../data/share/stale_accesses.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/access_limit.dart';
import '../../domain/server/obfuscation_handover.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/managed_rules.dart';
import '../servers/server_patches_providers.dart';
import '../traffic/traffic_providers.dart';

part 'share_providers.g.dart';

const AppLogger _logger = AppLogger('share');

typedef _IssuedChange = IssuedConfigs Function(IssuedConfigs configs);

/// An unreadable store only hides the reshare buttons, never revoking.
@Riverpod(keepAlive: true)
class IssuedConfigsController extends _$IssuedConfigsController {
  @override
  Future<IssuedConfigs> build() async {
    _owed.clear();
    switch (await (await _repository()).load()) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.failure('Could not read the issued configs', failure);
        return IssuedConfigs.empty;
    }
  }

  /// Changes the file did not take, each to go with the next write. A reread
  /// drops them: a reset or a restore has put another document in place.
  final List<_IssuedChange> _owed = [];

  Future<void> remember(IssuedAccess access, ContainerConfig config) =>
      _change((configs) => configs.added(access, config));

  /// For a caller that must undo a server change when the file cannot follow.
  Future<Result<void>> replace(
    IssuedAccess access,
    ContainerConfig config,
  ) async {
    IssuedConfigs change(IssuedConfigs configs) =>
        configs.added(access, config);
    final written = await _written(change);
    if (written is Success<void>) state = AsyncData(change(await future));
    return written;
  }

  Future<void> forget(Iterable<IssuedAccess> accesses) =>
      _change((configs) => configs.without(accesses));

  Future<void> clear(String serverId, String containerName) =>
      _change((configs) => configs.cleared(serverId, containerName));

  /// Otherwise sharing an access again would hand out the old address. Answers
  /// the accesses that moved, those the console issued among them.
  Future<List<IssuedAccess>> moveHost(
    Server server, {
    required String from,
    required String to,
  }) async {
    final moved = <(String, String), IssuedAccess>{};
    await _change((configs) {
      var changed = configs;
      for (final container in server.tunnelContainers) {
        for (final access in configs.accessesOf(
          server.id,
          container.containerName,
        )) {
          final stored = configs[access];
          if (stored == null) continue;
          final next = withIssuedHost(stored, from: from, to: to);
          if (identical(next, stored)) continue;
          changed = changed.added(access, next);
          moved[(access.containerName, access.clientId)] = access;
        }
      }
      return changed;
    });
    return [...moved.values];
  }

  /// Held in memory even when the file does not take it.
  Future<void> _change(_IssuedChange change) async {
    state = AsyncData(change(await future));
    if (await _written(change) case Failure(:final failure)) {
      _owed.add(change);
      _logger.failure('Could not store the issued configs', failure);
    }
  }

  /// On the document as stored, so an access the console issued stays in it
  /// and one that cannot be read is not written over.
  Future<Result<void>> _written(_IssuedChange change) async {
    var owed = const <_IssuedChange>[];
    final written = await (await _repository()).update((configs) {
      owed = [..._owed];
      return [...owed, change].fold(configs, (held, next) => next(held));
    });
    if (written is Success<void>) _owed.removeWhere(owed.contains);
    return written;
  }

  Future<IssuedConfigsRepository> _repository() async =>
      IssuedConfigsRepository(
        await ref.read(issuedConfigsStoreProvider.future),
      );
}

/// An unreadable store only skips the reminder, never blocks handing a config
/// over.
@Riverpod(keepAlive: true)
class StaleAccessesController extends _$StaleAccessesController {
  @override
  Future<StaleAccesses> build() async {
    switch (await (await _repository()).load()) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.failure(
          'Could not read the accesses waiting for a file',
          failure,
        );
        return StaleAccesses.empty;
    }
  }

  Future<void> mark(
    String serverId,
    String containerName,
    Iterable<String> clientIds,
  ) async => _write((await future).marked(serverId, containerName, clientIds));

  Future<void> handed(IssuedAccess access) async =>
      _write((await future).handed(access));

  Future<void> add(IssuedAccess access) async =>
      _write((await future).added(access));

  Future<void> clear(String serverId, String containerName) async =>
      _write((await future).cleared(serverId, containerName));

  Future<void> _write(StaleAccesses accesses) async {
    state = AsyncData(accesses);
    final written = await (await _repository()).save(accesses);
    if (written case Failure(:final failure)) {
      _logger.failure(
        'Could not store the accesses waiting for a file',
        failure,
      );
    }
  }

  Future<StaleAccessesRepository> _repository() async =>
      StaleAccessesRepository(
        await ref.read(staleAccessesStoreProvider.future),
      );
}

@immutable
final class ShareRequest {
  const ShareRequest({
    required this.server,
    required this.containers,
    required this.format,
    this.clientName = '',
    this.deviceName,
    this.expiresAt,
    this.keyBoundRules = KeyBoundRules.empty,
    this.includeXdrive = false,
  });

  final Server server;

  /// The first is what the receiver connects with, the rest its fallbacks.
  /// Never empty.
  final List<ContainerConfig> containers;

  /// The name, the deadline and the condition apply to every container.
  ContainerConfig get first => containers.first;

  final ShareFormat format;
  final String clientName;

  /// The XDRIVE entrance goes too, and with it the owner's Drive grant.
  final bool includeXdrive;

  /// Null while it answers to whatever [clientName] reduces to.
  final String? deviceName;

  /// Null for one that lives forever.
  final DateTime? expiresAt;

  /// Read only by this client: `wg-quick`, the original and third-party clients
  /// ignore it.
  final KeyBoundRules keyBoundRules;
}

/// A container without SSH credentials was imported: there is nothing to issue on.
bool issuesNewClient(Server server, ContainerConfig container) {
  if (server.credentials == null) return false;
  return switch (container.container?.protocol) {
    VpnProtocol.awg || VpnProtocol.wireGuard || VpnProtocol.xray => true,
    VpnProtocol.ssXray ||
    VpnProtocol.ikev2 ||
    VpnProtocol.openVpn ||
    VpnProtocol.local ||
    null => false,
  };
}

/// Yes when this device connects with it, handed it out, or it is XRay (a uuid
/// with the server parameters still on the machine). Not for a WireGuard peer
/// somebody else issued.
bool canReshare(
  ContainerConfig container, {
  required bool isOwn,
  required bool stored,
}) =>
    stored ||
    (isOwn && container.protocolConfig.isConnectable) ||
    container.container?.protocol == VpnProtocol.xray;

/// A container of a key handed over again. [client] is null for one that issues
/// nothing and travels as it stands.
typedef ResentContainer = ({
  ContainerConfig container,
  ServerClient? client,
  bool isOwn,
});

/// [name] is held by an access already. Nothing was issued.
///
/// [resendable] is every container asked for, in that order, or empty unless
/// each issuing one holds a [name] that can be handed over, see [canReshare].
typedef TakenName = ({String name, List<ResentContainer> resendable});

/// Kept out of the screen: issuing is a server write a rebuild must not repeat.
@riverpod
class ShareController extends _$ShareController {
  @override
  Future<SharePayload?> build() async => null;

  /// Null once a key is out or the attempt failed into [state].
  Future<TakenName?> share(ShareRequest request) =>
      keepingAlive(ref, () => _share(request));

  Future<TakenName?> _share(ShareRequest request) async {
    state = const AsyncLoading<SharePayload?>();
    try {
      final (:containers, :taken) = await _clientsFor(request);
      if (taken != null) {
        state = const AsyncData(null);
        return taken;
      }
      for (final issued in containers) {
        await _scheduleExpiry(request, issued);
      }
      final server = connectionServer(
        request.server,
        containers,
        policy: ref.read(serverTrafficPolicyProvider(request.server.id)),
        accessName: request.clientName,
        includeXdrive: request.includeXdrive,
      );
      final payload = switch (request.format) {
        // A multi-protocol key is only ever this port's document.
        ShareFormat.amnezia => amneziaPayload(server),
        ShareFormat.native => nativePayload(server, containers.first),
        ShareFormat.link => linkPayload(server, containers.first),
        ShareFormat.masque => masquePayload(server, containers.first),
      };
      state = payload == null
          ? AsyncError(
              const ConfigFailure(ConfigFailureReason.missing),
              StackTrace.current,
            )
          : AsyncData(payload);
    } on AppFailure catch (failure, stackTrace) {
      state = AsyncError(failure, stackTrace);
    }
    return null;
  }

  /// Allowed to fail on its own: the access exists either way, and its card says
  /// the deadline is not held.
  Future<void> _scheduleExpiry(
    ShareRequest request,
    ContainerConfig issued,
  ) async {
    final deadline = request.expiresAt;
    final clientId = clientIdOf(issued.protocolConfig);
    if (deadline == null || clientId == null) return;

    final result = await withServerPatches(
      ref,
      request.server.id,
      (patches) => patches.addKeyExpiry(
        issued.containerName,
        clientId,
        deadline.toUtc(),
      ),
    );
    if (result case Failure(:final failure)) {
      _logger.failure('Could not put the deadline on the server', failure);
    }
  }

  /// No client is issued: the receiver has the credentials. [passphrase] closes
  /// the private key and is optional, as with the backup file.
  Future<void> shareFullAccess(Server server, {String passphrase = ''}) async {
    state = const AsyncLoading<SharePayload?>();
    try {
      final closed = await serverWithClosedKey(
        fullAccessServer(server),
        passphrase,
      );
      if (!ref.mounted) return;
      state = AsyncData(amneziaPayload(closed, includeCredentials: true));
    } on AppFailure catch (failure, stackTrace) {
      if (!ref.mounted) return;
      state = AsyncError(failure, stackTrace);
    }
  }

  /// Nothing is issued, see [canReshare]. One key carries all of [resent], or
  /// none goes out. Left halfway, the accesses still wait for their file: nobody
  /// was shown one.
  Future<void> shareExisting({
    required Server server,
    required List<ResentContainer> resent,
    required String accessName,
  }) async {
    state = const AsyncLoading<SharePayload?>();
    try {
      final held = await ref.read(issuedConfigsControllerProvider.future);
      final containers = <ContainerConfig>[];
      final accesses = <IssuedAccess>[];
      for (final (:container, :client, :isOwn) in resent) {
        var handed = container;
        if (client != null) {
          final access = IssuedAccess(
            serverId: server.id,
            containerName: container.containerName,
            clientId: client.clientId,
          );
          accesses.add(access);
          handed = switch (held[access]) {
            final ContainerConfig stored => stored,
            _ when isOwn && container.protocolConfig.isConnectable => container,
            _ => await _rebuilt(server, container, client.clientId),
          };
          if (!ref.mounted) return;
        }
        containers.add(
          _underCondition(
            handed,
            rulesAt: managedRulesSourceFor(server, container),
            nextSetAt: obfuscationSourceFor(container),
            // Where the condition was not kept, the draft of the key stands in.
            rules: handed.keyBoundRules.isNotEmpty
                ? handed.keyBoundRules
                : resent.first.container.issuedRules,
            serverName: server.name,
            // From the access row: the ceiling may have changed since issue.
            limit: client?.limit,
          ),
        );
      }
      if (!ref.mounted) return;
      final payload = amneziaPayload(
        connectionServer(
          server,
          containers,
          policy: ref.read(serverTrafficPolicyProvider(server.id)),
          accessName: accessName,
        ),
      );
      final stale = ref.read(staleAccessesControllerProvider.notifier);
      state = AsyncData(payload);
      for (final access in accesses) {
        await stale.handed(access);
      }
    } on AppFailure catch (failure, stackTrace) {
      if (!ref.mounted) return;
      state = AsyncError(failure, stackTrace);
    }
  }

  Future<ContainerConfig> _rebuilt(
    Server server,
    ContainerConfig container,
    String clientId,
  ) async {
    final docker = container.container;
    if (docker == null) {
      throw const ConfigFailure(ConfigFailureReason.missing);
    }

    return withServerSession(
      ref,
      server,
      (session) async => ContainerConfig(
        containerName: container.containerName,
        protocolConfig: await xrayClientConfigFor(
          session: session,
          container: docker,
          hostName: endpointAddressOf(server, container),
          serverConfig: container.protocolConfig,
          clientId: clientId,
        ),
      ),
    );
  }

  void clear() => state = const AsyncData<SharePayload?>(null);

  /// The setter's name is filled in here, so a rename is not frozen into the
  /// draft. [rulesAt] and [nextSetAt] are read off the owner's record: the issued container is
  /// built anew and carries no patches.
  ContainerConfig _underCondition(
    ContainerConfig container, {
    required ManagedRulesSource? rulesAt,
    required ObfuscationSource? nextSetAt,
    required KeyBoundRules rules,
    required String serverName,
    AccessLimit? limit,
  }) {
    if (rules.isEmpty &&
        limit == null &&
        rulesAt == null &&
        nextSetAt == null) {
      return container;
    }
    return container.copyWith(
      keyBoundRules: rules.isEmpty
          ? null
          : rules.issuedBy.isEmpty
          ? rules.copyWith(issuedBy: serverName)
          : rules,
      keyLimit: limit,
      managedRules: rulesAt,
      obfuscationSource: nextSetAt,
    );
  }

  /// One SSH session for all of them. A container that issues nothing travels as
  /// it stands, so both kinds mix in one key.
  Future<({List<ContainerConfig> containers, TakenName? taken})> _clientsFor(
    ShareRequest request,
  ) async {
    final credentials = request.server.credentials;
    final issuing = [
      for (final container in request.containers)
        if (container.container != null &&
            issuesNewClient(request.server, container))
          container,
    ];
    if (credentials == null || issuing.isEmpty) {
      return (
        containers: [
          for (final container in request.containers)
            _underCondition(
              container,
              rulesAt: managedRulesSourceFor(request.server, container),
              nextSetAt: obfuscationSourceFor(container),
              rules: request.keyBoundRules,
              serverName: request.server.name,
            ),
        ],
        taken: null,
      );
    }

    SshSession? session;
    try {
      session = await openFreshSession(
        ref,
        request.server.hostName,
        credentials,
      );
      final taken = await _sameNamed(session, request, issuing);
      if (taken != null) return (containers: <ContainerConfig>[], taken: taken);
      final issued = <ContainerConfig>[];
      for (final container in request.containers) {
        issued.add(
          issuing.contains(container)
              ? await _issueOn(session, request, container)
              : _underCondition(
                  container,
                  rulesAt: managedRulesSourceFor(request.server, container),
                  nextSetAt: obfuscationSourceFor(container),
                  rules: request.keyBoundRules,
                  serverName: request.server.name,
                ),
        );
      }
      return (containers: issued, taken: null);
    } finally {
      await session?.close();
    }
  }

  /// Read off the server rather than the list's cache, which fills only once
  /// that tab has been opened.
  Future<TakenName?> _sameNamed(
    SshSession session,
    ShareRequest request,
    List<ContainerConfig> issuing,
  ) async {
    final name = request.clientName;
    if (name.isEmpty) return null;
    final held = await ref.read(issuedConfigsControllerProvider.future);
    var taken = false;
    var complete = true;
    final resendable = <ResentContainer>[];
    for (final container in request.containers) {
      final docker = container.container;
      if (docker == null || !issuing.contains(container)) {
        resendable.add((container: container, client: null, isOwn: false));
        continue;
      }
      final now = DateTime.now();
      final named = [
        for (final client in await readClients(
          session: session,
          container: docker,
          now: now,
        ))
          if (client.name == name) client,
      ];
      if (named.isNotEmpty) taken = true;

      final ownId = clientIdOf(container.protocolConfig);
      final client = named
          .where(
            (client) =>
                !client.paused &&
                !client.sweptOff &&
                !client.hasExpired(now) &&
                canReshare(
                  container,
                  isOwn: client.clientId == ownId,
                  stored: held.holds(
                    IssuedAccess(
                      serverId: request.server.id,
                      containerName: container.containerName,
                      clientId: client.clientId,
                    ),
                  ),
                ),
          )
          .firstOrNull;
      if (client == null) {
        complete = false;
        continue;
      }
      resendable.add((
        container: container,
        client: client,
        isOwn: client.clientId == ownId,
      ));
    }
    if (!taken) return null;
    return (
      name: name,
      resendable: complete ? resendable : <ResentContainer>[],
    );
  }

  Future<ContainerConfig> _issueOn(
    SshSession session,
    ShareRequest request,
    ContainerConfig container,
  ) async {
    final docker = container.container!;
    final issued = await issueAndRegisterClient(
      session: session,
      container: docker,
      hostName: endpointAddressOf(request.server, container),
      serverConfig: container.protocolConfig,
      name: request.clientName,
      deviceName: request.deviceName,
      expiresAt: request.expiresAt,
      now: DateTime.now(),
      includeXdrive: request.includeXdrive,
    );
    final clientId = issued.clientId;
    final config = _underCondition(
      ContainerConfig(
        containerName: container.containerName,
        protocolConfig: issued.config,
      ),
      rulesAt: managedRulesSourceFor(request.server, container),
      nextSetAt: obfuscationSourceFor(container),
      rules: request.keyBoundRules,
      serverName: request.server.name,
    );
    if (clientId != null) {
      await syncDeviceNames(session: session, server: request.server);
      // The only other place the private key of what was just handed over exists.
      await ref
          .read(issuedConfigsControllerProvider.notifier)
          .remember(
            IssuedAccess(
              serverId: request.server.id,
              containerName: config.containerName,
              clientId: clientId,
            ),
            config,
          );
    }
    return config;
  }
}
