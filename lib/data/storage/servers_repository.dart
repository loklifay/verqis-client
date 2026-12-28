import 'package:meta/meta.dart';

import '../../core/result.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/fallback_scope.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/traffic/provider_rules.dart';
import '../config/json_read.dart';
import '../config/server_catalog_codec.dart';
import '../config/server_codec.dart';
import 'secure_store.dart';

@immutable
final class ServersSnapshot {
  /// Lays [servers] out by [catalog], so the list comes out in the order shown
  /// and the catalog names each of them exactly once. [ownersWithSetOn] keeps
  /// only the owners still here.
  factory ServersSnapshot({
    required List<Server> servers,
    String? activeServerId,
    ServerCatalog catalog = ServerCatalog.empty,
    Set<String> ownersWithSetOn = const {},
  }) {
    final layout = catalog.normalizedFor(servers.map((server) => server.id));
    final byId = {for (final server in servers) server.id: server};
    final laid = [for (final id in layout.serverIds) ?byId[id]];
    return ServersSnapshot._(
      servers: laid,
      activeServerId: activeServerId,
      catalog: layout,
      ownersWithSetOn: ownersWithSetOn.intersection(_ownersOf(layout, laid)),
    );
  }

  static Set<String> _ownersOf(ServerCatalog catalog, List<Server> servers) => {
    for (final group in catalog.groups) SubscriptionRuleSet(group.id).key,
    for (final server in servers) ServerRuleSet(server.id).key,
  };

  const ServersSnapshot._({
    required this.servers,
    required this.activeServerId,
    required this.catalog,
    required this.ownersWithSetOn,
  });

  static final ServersSnapshot empty = ServersSnapshot(servers: const []);

  /// Never includes the serverless session, which is not stored or exported.
  final List<Server> servers;

  final String? activeServerId;

  final ServerCatalog catalog;

  /// The [RuleSetOwner.key]s whose accepted set is on, kept apart from the
  /// sets so that a session is refused while those cannot be read.
  final Set<String> ownersWithSetOn;

  /// Every [RuleSetOwner.key] the list holds.
  Set<String> get ruleSetOwners => _ownersOf(catalog, servers);

  Server? get activeServer => activeServerId == localSessionId
      ? localSessionServer
      : servers.withId(activeServerId) ??
            (servers.isEmpty ? null : servers.first);

  ServersSnapshot _with({
    List<Server>? servers,
    String? activeServerId,
    bool clearActive = false,
    ServerCatalog? catalog,
  }) => ServersSnapshot(
    servers: servers ?? this.servers,
    activeServerId: clearActive ? null : activeServerId ?? this.activeServerId,
    catalog: catalog ?? this.catalog,
    ownersWithSetOn: ownersWithSetOn,
  );

  ServersSnapshot _withServer(String id, Server Function(Server) change) =>
      _with(
        servers: [
          for (final server in servers)
            server.id == id ? change(server) : server,
        ],
      );

  /// Itself when the layout comes out the same, which an edit takes as
  /// nothing to write.
  ServersSnapshot withCatalog(ServerCatalog catalog) {
    final changed = _with(catalog: catalog);
    return changed.catalog == this.catalog ? this : changed;
  }

  /// Itself when the marks come out the same, which an edit takes as nothing
  /// to write.
  ServersSnapshot withOwnersWithSetOn(Set<String> owners) {
    final kept = owners.intersection(ruleSetOwners);
    if (kept.length == ownersWithSetOn.length &&
        kept.containsAll(ownersWithSetOn)) {
      return this;
    }
    return ServersSnapshot._(
      servers: servers,
      activeServerId: activeServerId,
      catalog: catalog,
      ownersWithSetOn: kept,
    );
  }

  /// A subscription laid in, new or updated: [group] holds [servers] in their
  /// order, and the servers it held that are not among them leave. The mark
  /// of one that left goes to a server of the same name, or to the first.
  ServersSnapshot settled(ServerGroup group, List<Server> servers) {
    final before = {...?catalog.groupWithId(group.id)?.serverIds};
    final ids = [for (final server in servers) server.id];
    final staying = {...ids};
    final others = [
      for (final server in this.servers)
        if (!before.contains(server.id) && !staying.contains(server.id)) server,
    ];
    final laid = group.copyWith(serverIds: ids);
    final layout = catalog.groupWithId(group.id) == null
        ? catalog.withGroup(laid)
        : catalog.updateGroup(group.id, (_) => laid);

    final active = activeServerId;
    final markLeaves =
        active != null && before.contains(active) && !staying.contains(active);
    String? replacement;
    if (markLeaves) {
      final gone = this.servers.withId(active)?.name;
      replacement =
          [
            for (final server in servers)
              if (server.name == gone) server.id,
          ].firstOrNull ??
          servers.firstOrNull?.id ??
          others.firstOrNull?.id;
    }
    return _with(
      servers: [...others, ...servers],
      catalog: layout,
      activeServerId: replacement,
      clearActive: markLeaves && replacement == null,
    );
  }

  ServersSnapshot _withoutServers(Set<String> ids) {
    final left = [
      for (final server in servers)
        if (!ids.contains(server.id)) server,
    ];
    final activeGone = ids.contains(activeServerId);
    return _with(
      servers: left,
      activeServerId: activeGone ? left.firstOrNull?.id : null,
      clearActive: activeGone && left.isEmpty,
    );
  }
}

/// Every edit runs on the list as stored when it is written, so two edits
/// begun on one reading, here or in the console, both land.
final class ServersRepository {
  ServersRepository(this._store);

  final SecureStore _store;

  /// A server stored without an id, as the original's backup lays it, gets
  /// one written down at once: each reading would mint another, and an edit
  /// by the id shown would find nothing.
  Future<Result<ServersSnapshot>> load() async {
    final Map<String, Object?> entries;
    switch (await _store.load()) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        entries = value;
    }
    final outdated = readObjectList(entries, StorageKeys.serversList).any(
      (json) =>
          readString(json, storedServerIdKey) == null || holdsLegacyXray(json),
    );
    if (!outdated) return Result.success(_decode(entries));
    return switch (await change((stored) => stored._with())) {
      Success(:final value) => Result.success(value),
      Failure() => Result.success(_decode(entries)),
    };
  }

  /// [edit] answering the list it was handed writes nothing. A list that
  /// cannot be read is not written over.
  Future<Result<ServersSnapshot>> change(
    ServersSnapshot Function(ServersSnapshot stored) edit,
  ) async {
    ServersSnapshot? next;
    final written = await _store.update((entries) {
      final stored = _decode(entries);
      final changed = next = edit(stored);
      return identical(changed, stored) ? null : _encode(changed);
    });
    return switch ((written, next)) {
      (Failure(:final failure), _) => Result.failure(failure),
      (Success(), final ServersSnapshot snapshot) => Result.success(snapshot),
      (Success(:final value), null) => Result.success(_decode(value)),
    };
  }

  /// At the end of [groupId], or of the top level without one.
  Future<Result<ServersSnapshot>> add(
    Server server, {
    String? groupId,
    bool activate = true,
  }) => change(
    (stored) => stored._with(
      servers: [...stored.servers, server],
      activeServerId: activate ? server.id : null,
      catalog: groupId == null
          ? null
          : stored.catalog.withServerAt(server.id, (
              groupId: groupId,
              index: stored.servers.length,
            )),
    ),
  );

  Future<Result<ServersSnapshot>> rename(String id, String name) => change(
    (stored) => stored._withServer(id, (server) => server.copyWith(name: name)),
  );

  Future<Result<ServersSnapshot>> setIcon(String id, ChosenIcon icon) => change(
    (stored) => stored._withServer(id, (server) => server.copyWith(icon: icon)),
  );

  Future<Result<ServersSnapshot>> setDefaultContainer(
    String id,
    String containerName,
  ) => change(
    (stored) => stored._withServer(
      id,
      (server) => server.withDefaultContainer(containerName),
    ),
  );

  Future<Result<ServersSnapshot>> setHidden(
    String id, {
    required bool hidden,
  }) => change(
    (stored) =>
        stored._withServer(id, (server) => server.copyWith(hidden: hidden)),
  );

  Future<Result<ServersSnapshot>> setFallbackScope(
    String id,
    FallbackScope scope,
  ) => change(
    (stored) => stored._withServer(
      id,
      (server) => server.copyWith(fallbackScope: scope),
    ),
  );

  Future<Result<ServersSnapshot>> replace(Server server) =>
      change((stored) => stored._withServer(server.id, (_) => server));

  /// On the server as stored. One gone meanwhile is left gone.
  Future<Result<ServersSnapshot>> edit(
    String id,
    Server Function(Server server) edit,
  ) => change((stored) {
    final server = stored.servers.withId(id);
    return server == null
        ? stored
        : stored._withServer(id, (_) => edit(server));
  });

  Future<Result<ServersSnapshot>> remove(String id) =>
      change((stored) => stored._withoutServers({id}));

  Future<Result<ServersSnapshot>> removeAll(Set<String> ids) =>
      change((stored) => stored._withoutServers(ids));

  /// Undoes a [removeAll]. A server already back changes nothing.
  Future<Result<ServersSnapshot>> putBackAll(
    List<({Server server, CatalogPlace place, bool active})> removed,
  ) => change((stored) {
    final known = {for (final server in stored.servers) server.id};
    final back = [
      for (final entry in removed)
        if (known.add(entry.server.id)) entry,
    ];
    if (back.isEmpty) return stored;
    return stored._with(
      servers: [...stored.servers, for (final entry in back) entry.server],
      activeServerId: [
        for (final entry in back)
          if (entry.active) entry.server.id,
      ].lastOrNull,
      // A group keeps the pin of a server removed from the list.
      catalog: stored.catalog.withServersBack([
        for (final entry in back)
          (id: entry.server.id, place: entry.place, pinned: false),
      ]),
    );
  });

  /// Undoes a [remove], as [putBackAll] for one.
  Future<Result<ServersSnapshot>> putBack(
    Server server, {
    required CatalogPlace place,
    required bool active,
  }) => putBackAll([(server: server, place: place, active: active)]);

  Future<Result<ServersSnapshot>> markActive(String id) =>
      change((stored) => stored._with(activeServerId: id));

  /// Forgets the choice. [ServersSnapshot] decides what an unchosen list
  /// resolves to.
  Future<Result<ServersSnapshot>> deactivate() =>
      change((stored) => stored._with(clearActive: true));

  /// By id, since an index from a filtered screen would move another server.
  /// A no-op writes nothing.
  Future<Result<ServersSnapshot>> moveServer(String id, CatalogPlace place) =>
      change(
        (stored) => stored.servers.withId(id) == null
            ? stored
            : stored.withCatalog(stored.catalog.withServerAt(id, place)),
      );

  /// Out of its group, to the top level just after it.
  Future<Result<ServersSnapshot>> moveOutOfGroup(String id) => change(
    (stored) => stored.withCatalog(stored.catalog.withServerOutOfGroup(id)),
  );

  Future<Result<ServersSnapshot>> moveGroup(String groupId, int index) =>
      change((stored) {
        final group = stored.catalog.groupWithId(groupId);
        return group == null
            ? stored
            : stored.withCatalog(
                stored.catalog.withEntryAt(GroupEntry(group), index),
              );
      });

  /// At the end of the top level, where [serverId] moves.
  Future<Result<ServersSnapshot>> createGroup(
    ServerGroup group, {
    String? serverId,
  }) => change((stored) {
    var catalog = stored.catalog.withGroup(group);
    if (serverId != null) {
      catalog = catalog.withServerAt(serverId, (groupId: group.id, index: 0));
    }
    return stored._with(catalog: catalog);
  });

  Future<Result<ServersSnapshot>> updateGroup(
    String groupId,
    ServerGroup Function(ServerGroup group) update,
  ) => change(
    (stored) => stored.withCatalog(stored.catalog.updateGroup(groupId, update)),
  );

  /// Its servers stay where it stood unless [withServers].
  Future<Result<ServersSnapshot>> deleteGroup(
    String groupId, {
    required bool withServers,
  }) => deleteGroups([groupId], withServers: withServers);

  /// In one write: an undo of all of them is one [putGroupBack].
  Future<Result<ServersSnapshot>> deleteGroups(
    Iterable<String> groupIds, {
    required bool withServers,
  }) => change((stored) {
    var catalog = stored.catalog;
    final servers = <String>{};
    for (final groupId in groupIds) {
      final group = catalog.groupWithId(groupId);
      if (group == null) continue;
      catalog = catalog.withoutGroup(groupId);
      servers.addAll(group.serverIds);
    }
    final ungrouped = stored._with(catalog: catalog);
    return withServers ? ungrouped._withoutServers(servers) : ungrouped;
  });

  /// Undoes a [deleteGroup]: the layout as it was, and the servers it took.
  Future<Result<ServersSnapshot>> putGroupBack(
    ServerCatalog before, {
    List<Server> servers = const [],
    String? activeServerId,
  }) => change((stored) {
    final known = {for (final server in stored.servers) server.id};
    return stored._with(
      servers: [
        ...stored.servers,
        for (final server in servers)
          if (!known.contains(server.id)) server,
      ],
      activeServerId: activeServerId,
      catalog: before,
    );
  });

  /// See [ServersSnapshot.settled].
  Future<Result<ServersSnapshot>> settleSubscription(
    ServerGroup group,
    List<Server> servers,
  ) => change((stored) => stored.settled(group, servers));

  static Map<String, Object?> _encode(ServersSnapshot snapshot) => {
    StorageKeys.serversList: [
      for (final server in snapshot.servers)
        {
          ...encodeServer(
            server,
            includeCredentials: true,
            includeLocalState: true,
          ),
          storedServerIdKey: server.id,
          if (server.hidden) storedServerHiddenKey: true,
          if (server.fallbackScope != FallbackScope.standard)
            storedFallbackScopeKey: server.fallbackScope.name,
          if (server.namesOnDeviceUntil case final until?)
            storedNamesOnDeviceKey: until.toUtc().toIso8601String(),
          storedPublicHostKey: ?server.publicHost,
        },
    ],
    StorageKeys.defaultServerId: snapshot.activeServerId,
    StorageKeys.serversCatalog: encodeServerCatalog(snapshot.catalog),
    StorageKeys.ruleSetsOn: [...snapshot.ownersWithSetOn],
  };

  /// A list stored before the marks presumes every owner on: which sets it
  /// had on is known again only once they are read.
  ServersSnapshot _decode(Map<String, Object?> entries) {
    final stored = readObjectList(entries, StorageKeys.serversList);
    final snapshot = ServersSnapshot(
      servers: [
        for (final json in stored)
          decodeServer(
            id: readString(json, storedServerIdKey) ?? newServerId(),
            json: json,
          ),
      ],
      activeServerId: readString(entries, StorageKeys.defaultServerId),
      catalog: decodeServerCatalog(entries, StorageKeys.serversCatalog),
    );
    return snapshot.withOwnersWithSetOn(
      entries.containsKey(StorageKeys.ruleSetsOn)
          ? readStringList(entries, StorageKeys.ruleSetsOn).toSet()
          : snapshot.ruleSetOwners,
    );
  }
}
