import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/geo/country_names.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/home_list_look.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/search_field.dart';
import 'catalog_rows.dart';
import 'dense_dropdown_rows.dart';
import 'dropdown_servers.dart';
import 'ping_order.dart';
import 'server_group_tile.dart';
import 'server_labels.dart';
import 'server_list_tile.dart';
import 'server_search.dart';
import 'server_shelf_bar.dart';
import 'server_shelves.dart';

sealed class _Place {
  const _Place();
}

final class _Everything extends _Place {
  const _Everything();
}

final class _Favorites extends _Place {
  const _Favorites();
}

final class _Searching extends _Place {
  const _Searching();
}

final class _InGroup extends _Place {
  const _InGroup(this.groupId);

  final String groupId;

  @override
  bool operator ==(Object other) =>
      other is _InGroup && other.groupId == groupId;

  @override
  int get hashCode => groupId.hashCode;
}

/// The rail skins: a column of places beside the servers of the chosen one.
/// It opens on the group holding the server in use. Servers outside every
/// group stand only under «All».
class DropdownRail extends ConsumerStatefulWidget {
  const DropdownRail({
    required this.look,
    required this.catalog,
    required this.servers,
    required this.activeId,
    required this.names,
    required this.onActivate,
    required this.height,
    this.order,
    this.tail,
    super.key,
  });

  final HomeListLook look;
  final ServerCatalog catalog;
  final List<Server> servers;
  final String? activeId;
  final CountryNames names;
  final ValueChanged<Server> onActivate;
  final double height;
  final ServerOrder? order;
  final Widget? tail;

  @override
  ConsumerState<DropdownRail> createState() => _DropdownRailState();
}

class _DropdownRailState extends ConsumerState<DropdownRail> {
  /// On glass the column darkens the pane instead of cutting a hole in it.
  static const double _glassRail = 0.45;

  late _Place _place = _initialPlace();
  String _query = '';
  Map<String, ServerShelf> _shelves = const {};

  _Place _initialPlace() {
    final active = widget.activeId;
    final group = active == null ? null : widget.catalog.groupOf(active);
    return group == null ? const _Everything() : _InGroup(group.id);
  }

  List<ServerGroup> get _groups => [
    for (final group in widget.catalog.groups)
      if (groupOfferedInDropdown(group, widget.activeId)) group,
  ];

  List<Server> get _favorites {
    final byId = widget.servers.byId();
    final favorites = [
      for (final group in _groups)
        for (final id in group.serverIds)
          if (group.pinned.contains(id))
            if (byId[id] case final Server server
                when offeredInDropdown(server, widget.activeId))
              server,
    ];
    return widget.order?.call(favorites) ?? favorites;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final groups = _groups;
    final favorites = _favorites;
    final place = switch (_place) {
      _Favorites() when favorites.isEmpty => const _Everything(),
      _InGroup(:final groupId) when !groups.any((g) => g.id == groupId) =>
        const _Everything(),
      final other => other,
    };
    final activeGroup = switch (widget.activeId) {
      final String id => widget.catalog.groupOf(id),
      null => null,
    };
    final labels = widget.look.railLabels;

    _RailItem item(
      _Place target,
      Widget icon,
      String label, {
      bool dot = false,
    }) => _RailItem(
      icon: icon,
      label: label,
      showLabel: labels,
      selected: place == target,
      holdsActive: dot,
      onTap: () => setState(() => _place = target),
    );

    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        height: constraints.maxHeight.isFinite
            ? constraints.maxHeight.clamp(0, widget.height)
            : widget.height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: widget.look.backing == HomeListBacking.glass
                  ? context.colors.surfaceSunken.withValues(alpha: _glassRail)
                  : context.colors.surfaceSunken,
              child: SizedBox(
                width: _RailItem.extentOf(context, labels: labels),
                child: ListView(
                  padding: EdgeInsets.symmetric(vertical: context.spacing.sm),
                  children: [
                    item(
                      const _Searching(),
                      const Icon(AppIcons.search),
                      l10n.serversSearchHint,
                    ),
                    item(
                      const _Everything(),
                      const Icon(AppIcons.viewList),
                      l10n.serverShelfAll,
                    ),
                    if (favorites.isNotEmpty)
                      item(
                        const _Favorites(),
                        const Icon(AppIcons.favorite),
                        l10n.serverShelfFavorites,
                      ),
                    for (final group in groups)
                      item(
                        _InGroup(group.id),
                        GroupMark(group: group, bare: true),
                        PrivateText.textOf(
                          ref,
                          group.name,
                          groupNamePrivacy(group),
                        ),
                        dot: group.id == activeGroup?.id,
                      ),
                  ],
                ),
              ),
            ),
            Expanded(child: _panel(context, place, favorites)),
          ],
        ),
      ),
    );
  }

  Widget _panel(BuildContext context, _Place place, List<Server> favorites) {
    final l10n = AppLocalizations.of(context);
    final offered = [
      for (final server in widget.servers)
        if (offeredInDropdown(server, widget.activeId)) server,
    ];
    return switch (place) {
      _Searching() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.all(context.spacing.sm),
            child: SearchField(
              hint: l10n.serversSearchHint,
              query: _query,
              onQuery: (query) => setState(() => _query = query),
            ),
          ),
          Expanded(
            child: _servers(
              findServers(
                offered,
                _query,
                widget.names,
                titleOf: (server) => serverTitle(server, l10n),
              ),
              empty: l10n.commonNothingFound,
            ),
          ),
        ],
      ),
      _Favorites() => _servers(favorites),
      _Everything() => _rows(
        dropdownRows(
          widget.catalog,
          widget.servers,
          activeId: widget.activeId,
          expanded: {for (final group in _groups) group.id},
          names: null,
          shelves: const {},
          order: widget.order,
        ),
        tail: widget.tail,
      ),
      _InGroup(:final groupId) => _group(context, groupId),
    };
  }

  Widget _group(BuildContext context, String groupId) {
    final rows = dropdownRows(
      widget.catalog,
      widget.servers,
      activeId: widget.activeId,
      expanded: {groupId},
      names: widget.look.regionChips ? widget.names : null,
      shelves: _shelves,
      order: widget.order,
    );
    final start = rows.indexWhere(
      (row) => row is CatalogGroupRow && row.group.id == groupId,
    );
    if (rows[start] case CatalogGroupRow(:final group)) {
      final members = <CatalogRow>[];
      for (final row in rows.skip(start + 1)) {
        if (row is CatalogGroupRow || row is CatalogServerRow && !row.inGroup) {
          break;
        }
        members.add(row);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _GroupHeader(group: group),
          Expanded(child: _rows(members)),
        ],
      );
    }
    return _rows(const []);
  }

  Widget _servers(List<Server> servers, {String? empty}) {
    if (servers.isEmpty && empty != null) {
      return Center(
        child: Text(
          empty,
          style: context.typography.label.copyWith(
            color: context.colors.textMuted,
          ),
        ),
      );
    }
    return _rows([
      for (final server in servers) CatalogServerRow(server, inGroup: false),
    ]);
  }

  Widget _rows(List<CatalogRow> rows, {Widget? tail}) => ListView.builder(
    padding: EdgeInsets.symmetric(vertical: context.spacing.xs),
    itemCount: rows.length + (tail == null ? 0 : 1),
    itemBuilder: (context, index) {
      if (index == rows.length) return tail;
      return switch (rows[index]) {
        CatalogServerRow(:final server) => _server(server),
        final CatalogShelvesRow row => CatalogShelvesTile(
          row: row,
          names: widget.names,
          onChosen: (shelf) =>
              setState(() => _shelves = {..._shelves, row.group.id: shelf}),
        ),
        CatalogGroupRow(:final group, :final open) => DenseGroupHeading(
          group: group,
          open: open,
        ),
      };
    },
  );

  Widget _server(Server server) {
    final selected = server.id == widget.activeId;
    void tap() => widget.onActivate(server);
    return widget.look.skin.isDense
        ? DenseServerTile(
            server: server,
            selected: selected,
            onTap: tap,
            look: widget.look,
          )
        : ServerListTile(
            server: server,
            selected: selected,
            onTap: tap,
            look: widget.look,
          );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.group});

  final ServerGroup group;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return Semantics(
      header: true,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          spacing.lg,
          spacing.md,
          spacing.lg,
          spacing.xs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PrivateText(
              group.name,
              category: groupNamePrivacy(group),
              style: context.typography.title,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              groupCaption(context, group),
              style: context.typography.label.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.icon,
    required this.label,
    required this.showLabel,
    required this.selected,
    required this.holdsActive,
    required this.onTap,
  });

  final Widget icon;
  final String label;
  final bool showLabel;
  final bool selected;

  /// The group the server in use stands in.
  final bool holdsActive;

  final VoidCallback onTap;

  static double _plateOf(BuildContext context) =>
      AppIconSize.md + context.spacing.md * 2 - context.spacing.xs;

  /// The column's width: the plate with a margin, or room for a short name.
  static double extentOf(BuildContext context, {required bool labels}) =>
      _plateOf(context) +
      context.spacing.sm * 2 +
      (labels ? context.spacing.lg : 0);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final foreground = selected ? colors.onAccent : colors.textSecondary;
    final plate = SizedBox.square(
      dimension: _plateOf(context),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? colors.accent : null,
          borderRadius: context.radii.smAll,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(
              child: IconTheme.merge(
                data: IconThemeData(size: AppIconSize.md, color: foreground),
                child: icon,
              ),
            ),
            if (holdsActive)
              PositionedDirectional(
                top: spacing.xs / 2,
                end: spacing.xs / 2,
                child: Container(
                  width: spacing.sm,
                  height: spacing.sm,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.success,
                    border: Border.all(color: colors.surfaceSunken, width: 2),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: showLabel ? '' : label,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: spacing.xs),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  plate,
                  if (showLabel)
                    Padding(
                      padding: EdgeInsets.only(top: spacing.xs / 2),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.typography.label.copyWith(
                          color: selected
                              ? colors.textPrimary
                              : colors.textMuted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
