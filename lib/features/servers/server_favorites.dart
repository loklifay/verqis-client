import 'package:meta/meta.dart';

import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';

/// What the favourites button of the server list opens: the starred servers
/// of every group, or of the folder [groupId].
@immutable
final class FavoritesScope {
  const FavoritesScope([this.groupId]);

  final String? groupId;

  @override
  bool operator ==(Object other) =>
      other is FavoritesScope && other.groupId == groupId;

  @override
  int get hashCode => groupId.hashCode;
}

/// The groups holding a starred server that still exists, in the catalog's
/// order.
List<ServerGroup> favoriteFolders(ServerCatalog catalog, List<Server> servers) {
  final known = {for (final server in servers) server.id};
  return [
    for (final group in catalog.groups)
      if (group.serverIds.any(
        (id) => group.pinned.contains(id) && known.contains(id),
      ))
        group,
  ];
}

/// The starred servers [scope] holds, the catalog's order kept.
List<Server> favoritesIn(
  FavoritesScope scope,
  ServerCatalog catalog,
  List<Server> servers,
) {
  final byId = servers.byId();
  return [
    for (final group in catalog.groups)
      if (scope.groupId == null || scope.groupId == group.id)
        for (final id in group.serverIds)
          if (group.pinned.contains(id)) ?byId[id],
  ];
}

/// [scope] while its folder still holds a star, every group's once it holds
/// none, and null once nothing is starred.
FavoritesScope? favoritesStanding(
  FavoritesScope scope,
  ServerCatalog catalog,
  List<Server> servers,
) {
  final folders = favoriteFolders(catalog, servers);
  if (folders.isEmpty) return null;
  final folder = scope.groupId;
  if (folder == null || folders.any((group) => group.id == folder)) {
    return scope;
  }
  return const FavoritesScope();
}
