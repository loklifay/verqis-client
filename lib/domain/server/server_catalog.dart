import 'package:meta/meta.dart';

import '../../core/collections.dart';
import '../../core/ids.dart';
import '../icons/chosen_icon.dart';
import 'subscription.dart';
import 'subscription_view.dart';

String newGroupId() => newLocalId();

/// Warned this far ahead of the end of a subscription's paid time.
const Duration _expiryNotice = Duration(days: 3);

enum ExpiryNotice { soon, ended }

/// Null while the end is unknown or further off than [_expiryNotice].
/// The device clock decides, so it warns and never stops a tunnel.
ExpiryNotice? expiryNoticeAt(DateTime? end, DateTime now) => switch (end) {
  null => null,
  final end when !end.isAfter(now) => ExpiryNotice.ended,
  final end when end.difference(now) <= _expiryNotice => ExpiryNotice.soon,
  _ => null,
};

/// A folder of servers, one level deep. A server sits in at most one.
@immutable
final class ServerGroup {
  const ServerGroup({
    required this.id,
    required this.name,
    this.icon,
    this.hidden = false,
    this.serverIds = const <String>[],
    this.pinned = const <String>{},
    this.source,
  });

  final String id;
  final String name;

  /// Null means never chosen.
  final ChosenIcon? icon;

  /// Hidden from the quick picker unless it holds the server in use.
  final bool hidden;

  /// In the order shown.
  final List<String> serverIds;

  /// Kept above the rest wherever the group's servers are listed.
  final Set<String> pinned;

  /// Set when the servers are a source's, in its order, not the user's.
  final GroupSource? source;

  bool get isManaged => source != null;

  /// [items] with the pinned ones first, each part keeping its own order.
  List<T> pinnedFirst<T>(Iterable<T> items, String Function(T item) idOf) => [
    for (final item in items)
      if (pinned.contains(idOf(item))) item,
    for (final item in items)
      if (!pinned.contains(idOf(item))) item,
  ];

  /// How the group's own screen orders and filters its servers, null for a
  /// group in the user's order.
  SubscriptionView? get view => switch (source) {
    SubscriptionSource(:final view) || PremiumSource(:final view) => view,
    null => null,
  };

  SubscriptionSource? get subscription => switch (source) {
    final SubscriptionSource subscription => subscription,
    _ => null,
  };

  /// When the source says the paid time ends, null when it named none.
  DateTime? get expiresAt => switch (source) {
    SubscriptionSource(:final arrival) => arrival.usage?.expire,
    PremiumSource(:final account) => account?.endsAt,
    null => null,
  };

  ServerGroup copyWith({
    String? name,
    ChosenIcon? icon,
    bool? hidden,
    List<String>? serverIds,
    Set<String>? pinned,
    GroupSource? source,
  }) => ServerGroup(
    id: id,
    name: name ?? this.name,
    icon: icon ?? this.icon,
    hidden: hidden ?? this.hidden,
    serverIds: serverIds ?? this.serverIds,
    pinned: pinned ?? this.pinned,
    source: source ?? this.source,
  );

  @override
  bool operator ==(Object other) =>
      other is ServerGroup &&
      other.id == id &&
      other.name == name &&
      other.icon == icon &&
      other.hidden == hidden &&
      listsEqual(other.serverIds, serverIds) &&
      other.pinned.length == pinned.length &&
      other.pinned.containsAll(pinned) &&
      other.source == source;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    icon,
    hidden,
    Object.hashAll(serverIds),
    Object.hashAllUnordered(pinned),
    source,
  );
}

/// One row of the top level.
sealed class CatalogEntry {
  const CatalogEntry();
}

@immutable
final class ServerEntry extends CatalogEntry {
  const ServerEntry(this.serverId);

  final String serverId;

  @override
  bool operator ==(Object other) =>
      other is ServerEntry && other.serverId == serverId;

  @override
  int get hashCode => serverId.hashCode;
}

@immutable
final class GroupEntry extends CatalogEntry {
  const GroupEntry(this.group);

  final ServerGroup group;

  @override
  bool operator ==(Object other) => other is GroupEntry && other.group == group;

  @override
  int get hashCode => group.hashCode;
}

/// A null [groupId] is the top level, [index] counts within it.
typedef CatalogPlace = ({String? groupId, int index});

/// Where a server stood, and whether it was pinned in its group there.
typedef StoodServer = ({String id, CatalogPlace place, bool pinned});

/// The layout of the server list: which servers share a group and in what
/// order everything stands. Membership lives here, not on a server, so a server
/// stays a description of the machine.
@immutable
final class ServerCatalog {
  const ServerCatalog(this.entries);

  static const ServerCatalog empty = ServerCatalog(<CatalogEntry>[]);

  final List<CatalogEntry> entries;

  List<ServerGroup> get groups => [
    for (final entry in entries)
      if (entry is GroupEntry) entry.group,
  ];

  /// Every server in the order shown, groups opened in place.
  List<String> get serverIds => [
    for (final entry in entries)
      ...switch (entry) {
        ServerEntry(:final serverId) => <String>[serverId],
        GroupEntry(:final group) => group.pinnedFirst(
          group.serverIds,
          (id) => id,
        ),
      },
  ];

  ServerGroup? groupWithId(String id) {
    for (final group in groups) {
      if (group.id == id) return group;
    }
    return null;
  }

  ServerGroup? groupOf(String serverId) {
    for (final group in groups) {
      if (group.serverIds.contains(serverId)) return group;
    }
    return null;
  }

  /// [groupOf] for every server at once.
  Map<String, ServerGroup> groupsByServer() {
    final found = <String, ServerGroup>{};
    for (final group in groups) {
      for (final id in group.serverIds) {
        found.putIfAbsent(id, () => group);
      }
    }
    return found;
  }

  CatalogPlace? placeOf(String serverId) {
    for (final (index, entry) in entries.indexed) {
      switch (entry) {
        case ServerEntry(serverId: final id) when id == serverId:
          return (groupId: null, index: index);
        case GroupEntry(:final group):
          final inGroup = group.serverIds.indexOf(serverId);
          if (inGroup >= 0) return (groupId: group.id, index: inGroup);
        case ServerEntry():
      }
    }
    return null;
  }

  /// [placeOf] for every server at once.
  Map<String, CatalogPlace> placesByServer() {
    final found = <String, CatalogPlace>{};
    for (final (index, entry) in entries.indexed) {
      switch (entry) {
        case ServerEntry(:final serverId):
          found.putIfAbsent(serverId, () => (groupId: null, index: index));
        case GroupEntry(:final group):
          for (final (inGroup, id) in group.serverIds.indexed) {
            found.putIfAbsent(id, () => (groupId: group.id, index: inGroup));
          }
      }
    }
    return found;
  }

  /// How each of [serverIds] stands, for [withServersBack]. One the layout
  /// does not know is left out.
  List<StoodServer> standing(Iterable<String> serverIds) {
    final places = placesByServer();
    final pinned = {
      for (final group in groups)
        ...group.pinned.intersection(group.serverIds.toSet()),
    };
    return [
      for (final id in serverIds)
        if (places[id] case final place?)
          (id: id, place: place, pinned: pinned.contains(id)),
    ];
  }

  /// Each of [serverIds] exactly once and nothing else: a server the layout
  /// does not know goes to the end, one it names twice keeps its first place,
  /// and an empty group stays.
  ServerCatalog normalizedFor(Iterable<String> serverIds) {
    final known = serverIds.toSet();
    final placed = <String>{};
    final groupIds = <String>{};
    final kept = <CatalogEntry>[];
    for (final entry in entries) {
      switch (entry) {
        case ServerEntry(:final serverId):
          if (known.contains(serverId) && placed.add(serverId)) kept.add(entry);
        case GroupEntry(:final group):
          if (!groupIds.add(group.id)) continue;
          kept.add(
            GroupEntry(
              group.copyWith(
                serverIds: [
                  for (final id in group.serverIds)
                    if (known.contains(id) && placed.add(id)) id,
                ],
              ),
            ),
          );
      }
    }
    for (final id in serverIds) {
      if (placed.add(id)) kept.add(ServerEntry(id));
    }
    return ServerCatalog(kept);
  }

  /// At the end of the top level.
  ServerCatalog withGroup(ServerGroup group) =>
      ServerCatalog([...entries, GroupEntry(group)]);

  ServerCatalog updateGroup(
    String id,
    ServerGroup Function(ServerGroup group) change,
  ) => ServerCatalog([
    for (final entry in entries)
      if (entry is GroupEntry && entry.group.id == id)
        GroupEntry(change(entry.group))
      else
        entry,
  ]);

  /// Its servers take its place, in their order.
  ServerCatalog withoutGroup(String id) => ServerCatalog([
    for (final entry in entries)
      if (entry is GroupEntry && entry.group.id == id)
        ...entry.group.serverIds.map(ServerEntry.new)
      else
        entry,
  ]);

  /// A server leaves its pin behind, an emptied group stays.
  ServerCatalog _withoutServers(Set<String> serverIds) => ServerCatalog(
    [
      for (final entry in entries)
        switch (entry) {
          ServerEntry(:final serverId) when serverIds.contains(serverId) =>
            null,
          GroupEntry(:final group)
              when group.serverIds.any(serverIds.contains) =>
            GroupEntry(
              group.copyWith(
                serverIds: [
                  for (final id in group.serverIds)
                    if (!serverIds.contains(id)) id,
                ],
                pinned: group.pinned.difference(
                  serverIds.intersection(group.serverIds.toSet()),
                ),
              ),
            ),
          _ => entry,
        },
    ].nonNulls.toList(),
  );

  /// Takes the server from wherever it stands. The index is read after that
  /// and clamped. A group that is not there means the end of the top level.
  ServerCatalog withServerAt(String serverId, CatalogPlace place) =>
      withServersAt([serverId], place);

  /// [withServerAt] for several, which land side by side in the order given.
  /// The index is read after all of them are taken out. One that stays in its
  /// group stays pinned.
  ServerCatalog withServersAt(List<String> serverIds, CatalogPlace place) {
    final moving = serverIds.toSet();
    final without = _withoutServers(moving);
    final groupId = place.groupId;
    final target = groupId == null ? null : without.groupWithId(groupId);
    if (target == null) {
      final index = groupId == null
          ? place.index.clamp(0, without.entries.length)
          : without.entries.length;
      return ServerCatalog(
        [...without.entries]
          ..insertAll(index, [for (final id in serverIds) ServerEntry(id)]),
      );
    }
    final ids = [...target.serverIds]
      ..insertAll(place.index.clamp(0, target.serverIds.length), serverIds);
    final stood = groupWithId(target.id);
    final pins = {
      for (final id in stood?.serverIds ?? const <String>[])
        if (moving.contains(id) && (stood?.pinned.contains(id) ?? false)) id,
    };
    // A drag past the pinned block cannot leave a server above it.
    return without.updateGroup(
      target.id,
      (group) => _pinnedFirstIn(
        group.copyWith(serverIds: ids, pinned: {...group.pinned, ...pins}),
      ),
    );
  }

  /// Each back at the place it left and pinned as it was, the front ones first
  /// so the places read as they were. All are taken out before the first lands.
  ServerCatalog withServersBack(List<StoodServer> servers) {
    final without = _withoutServers({for (final stood in servers) stood.id});
    final pins = {
      for (final stood in servers)
        if (stood.pinned) stood.id,
    };
    final groups = {for (final group in without.groups) group.id: group};
    final rows = [...without.entries];
    final members = <String, List<String>>{};
    for (final (:id, :place, pinned: _) in [
      ...servers,
    ]..sort((one, other) => one.place.index.compareTo(other.place.index))) {
      if (groups[place.groupId] case final group?) {
        final ids = members.putIfAbsent(group.id, () => [...group.serverIds]);
        ids.insert(place.index.clamp(0, ids.length), id);
      } else {
        rows.insert(
          place.groupId == null
              ? place.index.clamp(0, rows.length)
              : rows.length,
          ServerEntry(id),
        );
      }
    }
    return ServerCatalog([
      for (final entry in rows)
        switch (entry) {
          GroupEntry(:final group) => switch (members[group.id]) {
            final ids? => GroupEntry(
              _pinnedFirstIn(
                group.copyWith(
                  serverIds: ids,
                  pinned: {...group.pinned, ...pins.intersection(ids.toSet())},
                ),
              ),
            ),
            null => entry,
          },
          _ => entry,
        },
    ]);
  }

  /// A new [group] holding [serverIds] in the order the list shows them,
  /// standing where the first of them stood: in its place at the top level,
  /// or just after the folder it was in.
  ServerCatalog withServersGrouped(ServerGroup group, List<String> serverIds) {
    final moving = serverIds.toSet();
    final ordered = [
      for (final id in this.serverIds)
        if (moving.contains(id)) id,
    ];
    final first = entries.indexWhere(
      (entry) => switch (entry) {
        ServerEntry(:final serverId) => moving.contains(serverId),
        GroupEntry(:final group) => group.serverIds.any(moving.contains),
      },
    );
    final without = _withoutServers(moving);
    final kept = entries
        .take(first < 0 ? entries.length : first)
        .where(
          (entry) => !(entry is ServerEntry && moving.contains(entry.serverId)),
        )
        .length;
    final after = first >= 0 && entries[first] is GroupEntry ? 1 : 0;
    return ServerCatalog(
      [...without.entries]
        ..insert(kept + after, GroupEntry(group.copyWith(serverIds: ordered))),
    );
  }

  /// Out of its group, to the top level just after that group.
  ServerCatalog withServerOutOfGroup(String serverId) {
    final group = groupOf(serverId);
    if (group == null) return this;
    final groupIndex = entries.indexWhere(
      (entry) => entry is GroupEntry && entry.group.id == group.id,
    );
    return withServerAt(serverId, (groupId: null, index: groupIndex + 1));
  }

  /// Moves a top-level row. [index] is read after it is taken out.
  ServerCatalog withEntryAt(CatalogEntry entry, int index) {
    final from = entries.indexWhere((candidate) => _sameRow(candidate, entry));
    if (from < 0) return this;
    final moved = [...entries];
    final row = moved.removeAt(from);
    moved.insert(index.clamp(0, moved.length), row);
    return ServerCatalog(moved);
  }

  @override
  bool operator ==(Object other) =>
      other is ServerCatalog && listsEqual(other.entries, entries);

  @override
  int get hashCode => Object.hashAll(entries);
}

ServerGroup _pinnedFirstIn(ServerGroup group) =>
    group.copyWith(serverIds: group.pinnedFirst(group.serverIds, (id) => id));

bool _sameRow(CatalogEntry left, CatalogEntry right) => switch ((left, right)) {
  (ServerEntry(serverId: final a), ServerEntry(serverId: final b)) => a == b,
  (GroupEntry(group: final a), GroupEntry(group: final b)) => a.id == b.id,
  _ => false,
};
