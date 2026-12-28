import 'package:meta/meta.dart';

import '../../data/geo/country_names.dart';
import '../../domain/server/premium_servers.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';

/// What one chip above a group's servers leaves on screen.
sealed class ServerShelf {
  const ServerShelf();

  /// Whether a server with [place] stands on it.
  bool holds(ServerPlace place);
}

final class EveryServer extends ServerShelf {
  const EveryServer();

  @override
  bool holds(ServerPlace place) => true;
}

final class FavoriteServers extends ServerShelf {
  const FavoriteServers();

  @override
  bool holds(ServerPlace place) => place.favorite;
}

/// Premium's entrance for networks that let only listed addresses through.
final class AllowlistServers extends ServerShelf {
  const AllowlistServers();

  @override
  bool holds(ServerPlace place) => place.allowlist;
}

/// A continent of [continentCodes], or one of its subregions.
@immutable
final class RegionServers extends ServerShelf {
  const RegionServers(this.continent, [this.subregion]);

  final String continent;
  final String? subregion;

  @override
  bool holds(ServerPlace place) =>
      place.continent == continent &&
      (subregion == null || place.subregion == subregion);

  @override
  bool operator ==(Object other) =>
      other is RegionServers &&
      other.continent == continent &&
      other.subregion == subregion;

  @override
  int get hashCode => Object.hash(continent, subregion);
}

/// No flag, or one CLDR places nowhere.
final class UnplacedServers extends ServerShelf {
  const UnplacedServers();

  @override
  bool holds(ServerPlace place) => place.continent == null && !place.allowlist;
}

/// Where a server stands for its group's shelves and region sections.
@immutable
final class ServerPlace {
  const ServerPlace({
    this.favorite = false,
    this.allowlist = false,
    this.continent,
    this.subregion,
  });

  /// The allowlist entrance flies no country's flag and so lies nowhere.
  factory ServerPlace.of(
    String? country,
    CountryNames names, {
    required bool favorite,
    required bool allowlist,
  }) => switch (allowlist ? null : country) {
    final String code => ServerPlace(
      favorite: favorite,
      continent: names.continentOf(code),
      subregion: names.subregionOf(code),
    ),
    null => ServerPlace(favorite: favorite, allowlist: allowlist),
  };

  final bool favorite;
  final bool allowlist;
  final String? continent;
  final String? subregion;
}

/// Where [server] stands among the shelves of [group].
ServerPlace placeIn(ServerGroup group, Server server, CountryNames names) =>
    ServerPlace.of(
      server.country,
      names,
      favorite: group.pinned.contains(server.id),
      allowlist:
          group.source is PremiumSource &&
          isPremiumAllowlist(group.id, server.id),
    );

/// [wanted] while a chip offers it and it holds one of [places], else every
/// server, as when the last favourite was unstarred.
ServerShelf shelfStanding(
  ServerShelf wanted,
  List<ShelfCount> shelves,
  Iterable<ServerPlace> places,
) => shelves.isNotEmpty && places.any(wanted.holds)
    ? wanted
    : const EveryServer();

/// A chip: the shelf and how many of the servers shown stand on it.

typedef ShelfCount = ({ServerShelf shelf, int count});

/// The shelves worth a chip over [places], every one first. None when fewer
/// than two others would split the list.
List<ShelfCount> shelvesOf(Iterable<ServerPlace> places) {
  final all = places.toList();
  int count(ServerShelf shelf) => all.where(shelf.holds).length;
  final split = [
    for (final shelf in <ServerShelf>[
      const FavoriteServers(),
      const AllowlistServers(),
      for (final continent in continentCodes) RegionServers(continent),
      const UnplacedServers(),
    ])
      if (count(shelf) case final counted when counted > 0)
        (shelf: shelf, count: counted),
  ];
  if (split.length < 2) return const [];
  return [(shelf: const EveryServer(), count: all.length), ...split];
}

/// The subregions of the continent [chosen] lies on, when it splits into two
/// or more over [places].
List<ShelfCount> subshelvesOf(
  ServerShelf chosen,
  Iterable<ServerPlace> places,
  CountryNames names,
) {
  if (chosen is! RegionServers) return const [];
  final all = places.toList();
  final split = [
    for (final subregion in names.subregionsOf(chosen.continent))
      if (RegionServers(chosen.continent, subregion) case final shelf
          when all.any(shelf.holds))
        (shelf: shelf, count: all.where(shelf.holds).length),
  ];
  return split.length < 2 ? const [] : split;
}

/// One heading of the list sorted by region and what stands under it. A null
/// shelf heads nothing.
typedef ServerSection<T> = ({ServerShelf? shelf, List<T> items});

/// [items] under headings one level below [chosen]: everything splits into
/// the favourites, the allowlist, the continents and the unplaced, a continent
/// into its subregions. [items] keep their order inside a section.
List<ServerSection<T>> sectionsOf<T>(
  List<T> items,
  ServerPlace Function(T item) placeOf,
  ServerShelf chosen,
  CountryNames names,
) {
  final headings = switch (chosen) {
    RegionServers(:final continent, subregion: null) => [
      for (final subregion in names.subregionsOf(continent))
        RegionServers(continent, subregion),
    ],
    RegionServers() ||
    AllowlistServers() ||
    UnplacedServers() => const <ServerShelf>[],
    EveryServer() || FavoriteServers() => <ServerShelf>[
      if (chosen is EveryServer) ...[
        const FavoriteServers(),
        const AllowlistServers(),
      ],
      for (final continent in continentCodes) RegionServers(continent),
      const UnplacedServers(),
    ],
  };
  if (headings.isEmpty) return [(shelf: null, items: items)];
  final placed = <ServerShelf, List<T>>{};
  final rest = <T>[];
  for (final item in items) {
    final place = placeOf(item);
    final heading = headings.where((shelf) => shelf.holds(place)).firstOrNull;
    if (heading == null) {
      rest.add(item);
    } else {
      (placed[heading] ??= []).add(item);
    }
  }
  return [
    for (final heading in headings)
      if (placed[heading] case final under?) (shelf: heading, items: under),
    if (rest.isNotEmpty) (shelf: null, items: rest),
  ];
}

/// The order of the region sort: continent, then subregion, as CLDR lists
/// them. What lies nowhere goes last.
int compareRegions(ServerPlace left, ServerPlace right, CountryNames names) {
  int rank(String? code, List<String> order) => switch (code) {
    final String known when order.contains(known) => order.indexOf(known),
    _ => order.length,
  };
  final byContinent = rank(
    left.continent,
    continentCodes,
  ).compareTo(rank(right.continent, continentCodes));
  if (byContinent != 0) return byContinent;
  final subregions = names.subregionsOf(left.continent ?? '');
  return rank(
    left.subregion,
    subregions,
  ).compareTo(rank(right.subregion, subregions));
}
