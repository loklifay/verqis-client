import '../../data/geo/country_names.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import 'ping_order.dart';
import 'server_shelves.dart';

/// One line of a list that opens the catalog's groups in place.
sealed class CatalogRow {
  const CatalogRow();
}

final class CatalogServerRow extends CatalogRow {
  const CatalogServerRow(this.server, {required this.inGroup});

  final Server server;
  final bool inGroup;
}

final class CatalogGroupRow extends CatalogRow {
  const CatalogGroupRow(this.group, {required this.open});

  final ServerGroup group;
  final bool open;
}

/// The chips over the servers of an open group with a view.
final class CatalogShelvesRow extends CatalogRow {
  const CatalogShelvesRow(
    this.group, {
    required this.shelves,
    required this.subshelves,
    required this.chosen,
  });

  final ServerGroup group;
  final List<ShelfCount> shelves;
  final List<ShelfCount> subshelves;
  final ServerShelf chosen;
}

/// The members of [expanded] groups stand under them. [names] gives an open
/// group with a view its chips, [shelves] the one chosen in each. [order] sorts
/// inside a group, and the servers outside groups among their own places.
List<CatalogRow> catalogRows(
  ServerCatalog catalog,
  List<Server> servers, {
  required Set<String> expanded,
  bool Function(Server server) offered = _everyServer,
  bool Function(ServerGroup group) offersGroup = _everyGroup,
  CountryNames? names,
  Map<String, ServerShelf> shelves = const {},
  ServerOrder? order,
}) {
  final ordered = order ?? (servers) => servers;
  final byId = servers.byId();
  List<Server> membersOf(ServerGroup group) => group.pinnedFirst(
    ordered([
      for (final id in group.serverIds)
        if (byId[id] case final Server server when offered(server)) server,
    ]),
    (server) => server.id,
  );

  List<CatalogRow> open(ServerGroup group) {
    final members = membersOf(group);
    if (names == null || group.view == null) {
      return [
        for (final server in members) CatalogServerRow(server, inGroup: true),
      ];
    }
    final places = {
      for (final server in members) server.id: placeIn(group, server, names),
    };
    final offeredShelves = shelvesOf(places.values);
    final chosen = shelfStanding(
      shelves[group.id] ?? const EveryServer(),
      offeredShelves,
      places.values,
    );
    return [
      if (offeredShelves.isNotEmpty)
        CatalogShelvesRow(
          group,
          shelves: offeredShelves,
          subshelves: subshelvesOf(chosen, places.values, names),
          chosen: chosen,
        ),
      for (final server in members)
        if (places[server.id] case final place? when chosen.holds(place))
          CatalogServerRow(server, inGroup: true),
    ];
  }

  final loose = ordered([
    for (final entry in catalog.entries)
      if (entry case ServerEntry(:final serverId))
        if (byId[serverId] case final Server server when offered(server))
          server,
  ]).iterator;
  return [
    for (final entry in catalog.entries)
      ...switch (entry) {
        ServerEntry(:final serverId) => [
          if (byId[serverId] case final Server server
              when offered(server) && loose.moveNext())
            CatalogServerRow(loose.current, inGroup: false),
        ],
        GroupEntry(:final group) when offersGroup(group) => [
          CatalogGroupRow(group, open: expanded.contains(group.id)),
          if (expanded.contains(group.id)) ...open(group),
        ],
        GroupEntry() => const <CatalogRow>[],
      },
  ];
}

bool _everyServer(Server server) => true;

bool _everyGroup(ServerGroup group) => true;
