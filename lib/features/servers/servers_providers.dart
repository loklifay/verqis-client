import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/backup/local_copies.dart';
import '../../data/storage/servers_repository.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/fallback_scope.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/icons/chosen_icon.dart';
import '../settings/settings_providers.dart';

part 'servers_providers.g.dart';

/// [storageFailure] is set when the file could not be decrypted. The list is
/// then empty and the file left intact for a keychain that comes back.
@immutable
final class ServersState {
  const ServersState({required this.snapshot, this.storageFailure});

  final ServersSnapshot snapshot;
  final AppFailure? storageFailure;

  /// In the order shown.
  List<Server> get servers => snapshot.servers;

  ServerCatalog get catalog => snapshot.catalog;

  Server? get activeServer => snapshot.activeServer;
}

typedef RemovedServer = ({Server server, CatalogPlace place, bool active});

/// What deleted groups take with them, to be put back as they were.
typedef RemovedGroup = ({
  List<ServerGroup> groups,
  ServerCatalog before,
  List<Server> servers,
  String? activeServerId,
});

@Riverpod(keepAlive: true)
class ServersController extends _$ServersController {
  @override
  Future<ServersState> build() async {
    final repository = await ref.watch(serversRepositoryProvider.future);
    return switch (await repository.load()) {
      Success(:final value) => ServersState(snapshot: value),
      Failure(:final failure) => ServersState(
        snapshot: ServersSnapshot.empty,
        storageFailure: failure,
      ),
    };
  }

  Future<Result<void>> add(
    Server server, {
    String? groupId,
    bool activate = true,
  }) => _mutate(
    (repository) =>
        repository.add(server, groupId: groupId, activate: activate),
  );

  Future<Result<void>> rename(String id, String name) =>
      _mutate((repository) => repository.rename(id, name));

  Future<Result<void>> setIcon(String id, ChosenIcon icon) =>
      _mutate((repository) => repository.setIcon(id, icon));

  Future<Result<void>> setDefaultContainer(String id, String containerName) =>
      _mutate(
        (repository) => repository.setDefaultContainer(id, containerName),
      );

  Future<Result<void>> setHidden(String id, {required bool hidden}) =>
      _mutate((repository) => repository.setHidden(id, hidden: hidden));

  Future<Result<void>> setFallbackScope(String id, FallbackScope scope) =>
      _mutate((repository) => repository.setFallbackScope(id, scope));

  Future<Result<void>> replace(Server server) =>
      _mutate((repository) => repository.replace(server));

  /// On the server as stored when the edit lands, not as a notice last saw it.
  /// A server gone meanwhile is left gone.
  Future<Result<void>> edit(String id, Server Function(Server server) edit) =>
      _mutate((repository) => repository.edit(id, edit));

  /// [edit] runs on the list as stored when it is written: what is decided
  /// from a list read before a wait goes here, not into a plain setter.
  Future<Result<void>> change(
    ServersSnapshot Function(ServersSnapshot stored) edit,
  ) => _mutate((repository) => repository.change(edit));

  /// Null when the list had no such server.
  Future<Result<RemovedServer?>> remove(String id) async {
    final current = state.value?.snapshot ?? ServersSnapshot.empty;
    final server = current.servers.withId(id);
    final place = current.catalog.placeOf(id);
    final removed = server == null || place == null
        ? null
        : (
            server: server,
            place: place,
            active: current.activeServer?.id == id,
          );
    await (await ref.read(backupRepositoryProvider.future))
        .keepCopy(LocalCopyReason.serverDeleted, subject: removed?.server.name);
    ref.invalidate(localCopiesProvider);
    final result = await _mutate((repository) => repository.remove(id));
    return switch (result) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(removed),
    };
  }

  Future<Result<void>> putBack(RemovedServer removed) => _mutate(
    (repository) => repository.putBack(
      removed.server,
      place: removed.place,
      active: removed.active,
    ),
  );

  /// [remove] for several: one copy kept, one write, one undo.
  Future<Result<List<RemovedServer>>> removeAll(List<String> ids) async {
    final current = state.value?.snapshot ?? ServersSnapshot.empty;
    final servers = current.servers.byId();
    final places = current.catalog.placesByServer();
    final activeId = current.activeServer?.id;
    final removed = <RemovedServer>[
      for (final id in ids)
        if ((servers[id], places[id]) case (final server?, final place?))
          (server: server, place: place, active: activeId == id),
    ];
    await (await ref.read(backupRepositoryProvider.future)).keepCopy(
      LocalCopyReason.serverDeleted,
      subject: removed.length == 1 ? removed.single.server.name : null,
    );
    ref.invalidate(localCopiesProvider);
    final result = await _mutate(
      (repository) => repository.removeAll(ids.toSet()),
    );
    return switch (result) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(removed),
    };
  }

  Future<Result<void>> putBackAll(List<RemovedServer> removed) =>
      _mutate((repository) => repository.putBackAll(removed));

  /// Side by side at [place], in the order given. A server gone meanwhile is
  /// left out. Yields where they stood, for [putServersBack].
  Future<Result<List<StoodServer>>> moveServers(
    List<String> ids,
    CatalogPlace place,
  ) async {
    var before = const <StoodServer>[];
    final result = await change((stored) {
      // The catalog names every stored server and no other.
      before = stored.catalog.standing(ids);
      return stored.withCatalog(
        stored.catalog.withServersAt([
          for (final stood in before) stood.id,
        ], place),
      );
    });
    return switch (result) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(before),
    };
  }

  /// Undoes [moveServers]: each goes back where it stood, pinned as it was.
  /// A server gone meanwhile stays gone.
  Future<Result<void>> putServersBack(List<StoodServer> before) =>
      change((stored) {
        final known = {for (final server in stored.servers) server.id};
        return stored.withCatalog(
          stored.catalog.withServersBack([
            for (final stood in before)
              if (known.contains(stood.id)) stood,
          ]),
        );
      });

  /// A new group of [ids] where the first of them stood. Yields its id.
  Future<Result<String>> groupServers(String name, List<String> ids) async {
    final group = ServerGroup(id: newGroupId(), name: name);
    final result = await change(
      (stored) =>
          stored.withCatalog(stored.catalog.withServersGrouped(group, ids)),
    );
    return switch (result) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(group.id),
    };
  }

  Future<Result<void>> activate(String id) =>
      _mutate((repository) => repository.markActive(id));

  Future<Result<void>> deactivate() =>
      _mutate((repository) => repository.deactivate());

  Future<Result<void>> moveServer(String id, CatalogPlace place) =>
      _mutate((repository) => repository.moveServer(id, place));

  Future<Result<void>> moveOutOfGroup(String id) =>
      _mutate((repository) => repository.moveOutOfGroup(id));

  /// Yields the index it stood at, which a second call puts it back to.
  Future<Result<int>> moveGroup(String groupId, int index) async {
    var from = -1;
    final result = await change((stored) {
      final catalog = stored.catalog;
      from = catalog.entries.indexWhere(
        (entry) => entry is GroupEntry && entry.group.id == groupId,
      );
      final group = catalog.groupWithId(groupId);
      return group == null
          ? stored
          : stored.withCatalog(catalog.withEntryAt(GroupEntry(group), index));
    });
    return switch (result) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(from),
    };
  }

  /// Returns the new group's id.
  Future<Result<String>> createGroup(String name, {String? serverId}) async {
    final group = ServerGroup(id: newGroupId(), name: name);
    final result = await _mutate(
      (repository) => repository.createGroup(group, serverId: serverId),
    );
    return switch (result) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(group.id),
    };
  }

  /// Returns the new group's id.
  Future<Result<String>> addGroupWith(String name, List<Server> servers) async {
    final group = ServerGroup(id: newGroupId(), name: name);
    final result = await _mutate(
      (repository) => repository.settleSubscription(group, servers),
    );
    return switch (result) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(group.id),
    };
  }

  /// A subscription renamed here stops taking the provider's title.
  Future<Result<void>> renameGroup(String groupId, String name) => _mutate(
    (repository) => repository.updateGroup(
      groupId,
      (group) => group.copyWith(
        name: name,
        source: group.subscription?.copyWith(followsTitle: false),
      ),
    ),
  );

  Future<Result<void>> updateGroup(
    String groupId,
    ServerGroup Function(ServerGroup group) change,
  ) => _mutate((repository) => repository.updateGroup(groupId, change));

  /// A group in the user's order keeps the pinned block at its head, so a
  /// drag index means the same as the list shown.
  Future<Result<void>> setPinned(
    String groupId,
    String serverId, {
    required bool pinned,
  }) => updateGroup(
    groupId,
    (group) => _withPinned(group, {serverId}, pinned: pinned),
  );

  /// [setPinned] for every one of [ids] that stands in a group.
  Future<Result<void>> setPinnedAll(Set<String> ids, {required bool pinned}) =>
      change((stored) {
        var catalog = stored.catalog;
        for (final group in stored.catalog.groups) {
          if (!group.serverIds.any(ids.contains)) continue;
          catalog = catalog.updateGroup(
            group.id,
            (group) => _withPinned(group, ids, pinned: pinned),
          );
        }
        return stored.withCatalog(catalog);
      });

  static ServerGroup _withPinned(
    ServerGroup group,
    Set<String> ids, {
    required bool pinned,
  }) {
    final members = ids.intersection(group.serverIds.toSet());
    final changed = group.copyWith(
      pinned: pinned
          ? {...group.pinned, ...members}
          : group.pinned.difference(members),
    );
    return group.isManaged
        ? changed
        : changed.copyWith(
            serverIds: changed.pinnedFirst(changed.serverIds, (id) => id),
          );
  }

  Future<Result<void>> settleSubscription(
    ServerGroup group,
    List<Server> servers,
  ) => _mutate((repository) => repository.settleSubscription(group, servers));

  Future<Result<void>> setGroupIcon(String groupId, ChosenIcon icon) => _mutate(
    (repository) =>
        repository.updateGroup(groupId, (group) => group.copyWith(icon: icon)),
  );

  Future<Result<void>> setGroupHidden(String groupId, {required bool hidden}) =>
      _mutate(
        (repository) => repository.updateGroup(
          groupId,
          (group) => group.copyWith(hidden: hidden),
        ),
      );

  /// Null when there was no such group. A local copy is kept first when
  /// servers go with it, as for a single server.
  Future<Result<RemovedGroup?>> deleteGroup(
    String groupId, {
    required bool withServers,
  }) => deleteGroups([groupId], withServers: withServers);

  /// Null when none of them is here. One undo puts them all back.
  Future<Result<RemovedGroup?>> deleteGroups(
    List<String> groupIds, {
    required bool withServers,
  }) async {
    final current = state.value?.snapshot ?? ServersSnapshot.empty;
    final groups = [
      for (final id in groupIds) ?current.catalog.groupWithId(id),
    ];
    if (groups.isEmpty) return const Result.success(null);
    final removed = (
      groups: groups,
      before: current.catalog,
      servers: withServers
          ? current.servers.withIds([
              for (final group in groups) ...group.serverIds,
            ])
          : const <Server>[],
      activeServerId: current.activeServerId,
    );
    if (withServers && removed.servers.isNotEmpty) {
      await (await ref.read(backupRepositoryProvider.future)).keepCopy(
        LocalCopyReason.serverDeleted,
        subject: groups.map((group) => group.name).join(', '),
      );
      ref.invalidate(localCopiesProvider);
    }
    final result = await _mutate(
      (repository) => repository.deleteGroups([
        for (final group in groups) group.id,
      ], withServers: withServers),
    );
    return switch (result) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(removed),
    };
  }

  Future<Result<void>> putGroupBack(RemovedGroup removed) => _mutate(
    (repository) => repository.putGroupBack(
      removed.before,
      servers: removed.servers,
      activeServerId: removed.servers.isEmpty ? null : removed.activeServerId,
    ),
  );

  /// The edit is made on the file, never on what is shown, as the two can
  /// differ after an unreadable file or a halted restore. An unreadable file
  /// is not written over, one read again clears [ServersState.storageFailure].
  Future<Result<void>> _mutate(
    Future<Result<ServersSnapshot>> Function(ServersRepository repository)
    action,
  ) async {
    final repository = await ref.read(serversRepositoryProvider.future);
    switch (await action(repository)) {
      case Success(:final value):
        state = AsyncData(ServersState(snapshot: value));
        return const Result.success(null);
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }
}

@Riverpod(keepAlive: true)
Server? activeServer(Ref ref) =>
    ref.watch(serversControllerProvider).value?.activeServer;

/// What the next session raises, null without a server or a protocol in it.
@Riverpod(keepAlive: true)
VpnProtocol? activeProtocol(Ref ref) =>
    ref.watch(activeServerProvider)?.defaultContainer?.container?.protocol;

@Riverpod(keepAlive: true)
Server? serverById(Ref ref, String id) {
  for (final server
      in ref.watch(serversControllerProvider).value?.servers ??
          const <Server>[]) {
    if (server.id == id) return server;
  }
  return null;
}

@Riverpod(keepAlive: true)
bool localSessionActive(Ref ref) =>
    ref.watch(activeServerProvider)?.isLocalSession ?? false;

/// Android only. Separate from the switch below so tests can run off a phone.
@Riverpod(keepAlive: true)
bool localSessionEngine(Ref ref) => Platform.isAndroid;

/// Needs the bypass on too: the session is nothing but the bypass.
@Riverpod(keepAlive: true)
bool localSessionSupported(Ref ref) =>
    ref.watch(localSessionEngineProvider) &&
    ref.watch(dpiBypassEnabledControllerProvider);

/// Null once either is gone, which such a screen answers with
/// `MissingServerScreen`.
@riverpod
({Server server, ContainerConfig container})? tunnelContainer(
  Ref ref,
  String serverId,
  String containerName,
) {
  final server = ref
      .watch(serversControllerProvider)
      .value
      ?.servers
      .withId(serverId);
  final container = server?.tunnelContainerNamed(containerName);
  if (server == null || container == null) return null;
  return (server: server, container: container);
}
