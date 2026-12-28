import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/geo/country_names.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_toggle_chip.dart';
import 'catalog_rows.dart';
import 'server_shelves.dart';

String _shelfTitle(
  ServerShelf shelf,
  CountryNames names,
  AppLocalizations l10n,
) => switch (shelf) {
  EveryServer() => l10n.serverShelfAll,
  FavoriteServers() => l10n.serverShelfFavorites,
  AllowlistServers() => l10n.serverShelfAllowlist,
  UnplacedServers() => l10n.serverShelfUnplaced,
  RegionServers(:final continent, :final subregion) =>
    names.nameOf(subregion ?? continent) ?? subregion ?? continent,
};

class CatalogShelvesTile extends StatelessWidget {
  const CatalogShelvesTile({
    required this.row,
    required this.names,
    required this.onChosen,
    super.key,
  });

  final CatalogShelvesRow row;
  final CountryNames names;
  final ValueChanged<ServerShelf> onChosen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(start: context.spacing.lg),
    child: ServerShelfBars(
      shelves: row.shelves,
      subshelves: row.subshelves,
      chosen: row.chosen,
      names: names,
      onChosen: onChosen,
    ),
  );
}

/// The chips of a group, and under a chosen continent its subregions. A
/// subregion chosen again gives the whole continent back.
class ServerShelfBars extends StatelessWidget {
  const ServerShelfBars({
    required this.shelves,
    required this.subshelves,
    required this.chosen,
    required this.onChosen,
    required this.names,
    super.key,
  });

  final List<ShelfCount> shelves;
  final List<ShelfCount> subshelves;
  final ServerShelf chosen;
  final ValueChanged<ServerShelf> onChosen;
  final CountryNames names;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (shelves.isNotEmpty)
        _Bar(
          shelves: shelves,
          names: names,
          isChosen: (candidate) => switch ((candidate, chosen)) {
            (
              RegionServers(:final continent),
              RegionServers(continent: final on),
            ) =>
              continent == on,
            _ => candidate == chosen,
          },
          onChosen: onChosen,
        ),
      if (subshelves.isNotEmpty)
        _Bar(
          shelves: subshelves,
          names: names,
          isChosen: (candidate) => candidate == chosen,
          onChosen: (shelf) => onChosen(
            shelf == chosen && shelf is RegionServers
                ? RegionServers(shelf.continent)
                : shelf,
          ),
        ),
    ],
  );
}

/// One row of chips, scrolled sideways when it does not fit.
class _Bar extends StatelessWidget {
  const _Bar({
    required this.shelves,
    required this.isChosen,
    required this.onChosen,
    required this.names,
  });

  final List<ShelfCount> shelves;
  final bool Function(ServerShelf shelf) isChosen;
  final ValueChanged<ServerShelf> onChosen;
  final CountryNames names;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SizedBox(
      height: kMinInteractiveDimension,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: shelves.length,
        separatorBuilder: (context, _) => SizedBox(width: context.spacing.sm),
        itemBuilder: (context, index) {
          final (:shelf, :count) = shelves[index];
          return AppToggleChip(
            label: l10n.serverShelfCount(
              _shelfTitle(shelf, names, l10n),
              count,
            ),
            selected: isChosen(shelf),
            onTap: () => onChosen(shelf),
          );
        },
      ),
    );
  }
}

/// A section of the list sorted by region, as "Europe • 23".
class ServerShelfHeading extends StatelessWidget {
  const ServerShelfHeading({
    required this.shelf,
    required this.count,
    required this.names,
    super.key,
  });

  final ServerShelf shelf;
  final int count;
  final CountryNames names;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final heading = AppSectionHeader(
      title: l10n.serverShelfCount(_shelfTitle(shelf, names, l10n), count),
    );
    if (shelf is! AllowlistServers) return heading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [heading, const AllowlistHint()],
    );
  }
}

/// What the allowlist entrance is for: its name is the gateway's, a country's.
class AllowlistHint extends StatelessWidget {
  const AllowlistHint({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(
      start: context.spacing.xs,
      bottom: context.spacing.sm,
    ),
    child: Text(
      AppLocalizations.of(context).serverShelfAllowlistHint,
      style: context.typography.label.copyWith(color: context.colors.textMuted),
    ),
  );
}
