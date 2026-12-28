import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/glass_look.dart';
import '../../data/geo/country_names.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/home_list_look.dart';
import '../../domain/settings/modal_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_glass.dart';
import '../../shared/widgets/app_surface.dart';
import 'catalog_rows.dart';
import 'dense_dropdown_rows.dart';
import 'dropdown_rail.dart';
import 'group_list_rows.dart';
import 'ping_order.dart';
import 'server_group_tile.dart';
import 'server_labels.dart';
import 'server_list_row.dart';
import 'server_list_tile.dart';
import 'server_shelf_bar.dart';
import 'server_shelves.dart';

/// The servers of the dropdown under the ring in the skin of [look].
/// The dropdown and the preview of its settings draw the same thing.
class DropdownServers extends StatelessWidget {
  const DropdownServers({
    required this.look,
    required this.catalog,
    required this.servers,
    required this.activeId,
    required this.names,
    required this.expanded,
    required this.shelves,
    required this.onFlip,
    required this.onShelf,
    required this.onActivate,
    required this.maximumHeight,
    this.order,
    this.scroll,
    this.tail,
    super.key,
  });

  final HomeListLook look;
  final ServerCatalog catalog;
  final List<Server> servers;
  final String? activeId;
  final CountryNames names;
  final Set<String> expanded;
  final Map<String, ServerShelf> shelves;
  final ValueChanged<String> onFlip;
  final void Function(String groupId, ServerShelf shelf) onShelf;
  final ValueChanged<Server> onActivate;
  final double maximumHeight;

  /// Null for the stored order.
  final ServerOrder? order;
  final ScrollController? scroll;

  /// After the last server, as the session with no server is.
  final Widget? tail;

  @override
  Widget build(BuildContext context) {
    final body = look.skin.hasRail
        ? DropdownRail(
            look: look,
            catalog: catalog,
            servers: servers,
            activeId: activeId,
            names: names,
            onActivate: onActivate,
            height: maximumHeight,
            order: order,
            tail: tail,
          )
        : ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maximumHeight),
            child: _CatalogList(
              look: look,
              rows: dropdownRows(
                catalog,
                servers,
                activeId: activeId,
                expanded: expanded,
                names: look.regionChips ? names : null,
                shelves: shelves,
                order: order,
              ),
              activeId: activeId,
              names: names,
              onFlip: onFlip,
              onShelf: onShelf,
              onActivate: onActivate,
              scroll: scroll,
              tail: tail,
            ),
          );
    if (!(look.skin.isDense && look.protocolColumn)) return body;
    final l10n = AppLocalizations.of(context);
    return TagColumn(
      width: tagColumnWidth(context, {
        for (final server in servers)
          if (server.defaultContainer case final container?)
            protocolTag(container, l10n),
      }),
      child: body,
    );
  }
}

/// The one in use is offered even when hidden, and so is its group: the list
/// carries the tick.
List<CatalogRow> dropdownRows(
  ServerCatalog catalog,
  List<Server> servers, {
  required String? activeId,
  required Set<String> expanded,
  required CountryNames? names,
  required Map<String, ServerShelf> shelves,
  required ServerOrder? order,
}) => catalogRows(
  catalog,
  servers,
  expanded: expanded,
  names: names,
  shelves: shelves,
  offered: (server) => offeredInDropdown(server, activeId),
  offersGroup: (group) => groupOfferedInDropdown(group, activeId),
  order: order,
);

/// The groups that stand open as the dropdown opens.
Set<String> openFoldersOf(
  HomeListFolders folders,
  ServerCatalog catalog, {
  required String? activeId,
  required Set<String> remembered,
}) => switch (folders) {
  HomeListFolders.active => {
    if (activeId != null) ?catalog.groupOf(activeId)?.id,
  },
  HomeListFolders.all => {for (final group in catalog.groups) group.id},
  HomeListFolders.remembered => remembered,
};

bool offeredInDropdown(Server server, String? activeId) =>
    !server.hidden || server.id == activeId;

bool groupOfferedInDropdown(ServerGroup group, String? activeId) =>
    !group.hidden || group.serverIds.contains(activeId);

class _CatalogList extends StatelessWidget {
  const _CatalogList({
    required this.look,
    required this.rows,
    required this.activeId,
    required this.names,
    required this.onFlip,
    required this.onShelf,
    required this.onActivate,
    required this.scroll,
    required this.tail,
  });

  final HomeListLook look;
  final List<CatalogRow> rows;
  final String? activeId;
  final CountryNames names;
  final ValueChanged<String> onFlip;
  final void Function(String groupId, ServerShelf shelf) onShelf;
  final ValueChanged<Server> onActivate;
  final ScrollController? scroll;
  final Widget? tail;

  @override
  Widget build(BuildContext context) {
    final extra = tail;
    final list = ListView.builder(
      controller: scroll,
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: rows.length + (extra == null ? 0 : 1),
      itemBuilder: (context, index) {
        if (index == rows.length) return extra;
        return switch (rows[index]) {
          CatalogServerRow(:final server, :final inGroup) => _server(
            context,
            server,
            inGroup,
          ),
          final CatalogShelvesRow row => CatalogShelvesTile(
            row: row,
            names: names,
            onChosen: (shelf) => onShelf(row.group.id, shelf),
          ),
          final CatalogGroupRow row => _group(row),
        };
      },
    );
    // Desktop adds its own fading bar, so this one stays put.
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(
        controller: scroll,
        thumbVisibility: scroll != null,
        child: list,
      ),
    );
  }

  Widget _server(BuildContext context, Server server, bool inGroup) {
    final selected = server.id == activeId;
    void tap() => onActivate(server);
    return switch (look.skin) {
      HomeListSkin.dense || HomeListSkin.railDense => DenseServerTile(
        server: server,
        selected: selected,
        onTap: tap,
        look: look,
        indented: inGroup,
      ),
      HomeListSkin.serverList => ServerListRow(
        server: server,
        selected: selected,
        onTap: tap,
        indented: inGroup,
      ),
      HomeListSkin.classic || HomeListSkin.rail => Padding(
        padding: EdgeInsetsDirectional.only(
          start: inGroup ? context.spacing.lg : 0,
        ),
        child: ServerListTile(
          server: server,
          selected: selected,
          onTap: tap,
          look: look,
        ),
      ),
    };
  }

  Widget _group(CatalogGroupRow row) {
    final holdsActive = row.group.serverIds.contains(activeId);
    void flip() => onFlip(row.group.id);
    return switch (look.skin) {
      HomeListSkin.dense || HomeListSkin.railDense => DenseGroupHeading(
        group: row.group,
        open: row.open,
        onTap: flip,
      ),
      HomeListSkin.serverList => FolderListRow(
        group: row.group,
        open: row.open,
        holdsActive: holdsActive,
        onToggle: flip,
      ),
      HomeListSkin.classic || HomeListSkin.rail => CatalogGroupTile(
        row: row,
        holdsActive: holdsActive,
        onTap: flip,
      ),
    };
  }
}

/// What the dropdown and its preview stand on, by [HomeListBacking].
/// The glass keeps a hairline edge so it does not melt into a dark screen.
/// A glass theme's own glass outranks the backing.
class DropdownGround extends StatelessWidget {
  const DropdownGround({required this.backing, required this.child, super.key});

  final HomeListBacking backing;
  final Widget child;

  /// Of the raised colour: the blur shows through, and without the blur the
  /// pane is nearly solid.
  static const double _glassShare = 0.72;
  static const double _unblurredShare = 0.96;
  static const double _edgeShare = 0.1;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (context.glass != null) {
      return AppSurface(
        color: colors.surfaceRaised,
        borderRadius: context.radii.lgAll,
        floating: true,
        part: GlassPart.homeList,
        child: Material(type: MaterialType.transparency, child: child),
      );
    }
    final blurs = context.blurs;
    final glass = backing == HomeListBacking.glass;
    return AppGlass(
      borderRadius: context.radii.lgAll,
      sigma: glass && blurs ? glassSigmaOf(GlassBlur.medium) : null,
      color: switch (backing) {
        HomeListBacking.raised => colors.surfaceRaised,
        HomeListBacking.flat => colors.surfaceSunken,
        HomeListBacking.glass => colors.surfaceRaised.withValues(
          alpha: blurs ? _glassShare : _unblurredShare,
        ),
      },
      border: glass
          ? Border.all(color: colors.textPrimary.withValues(alpha: _edgeShare))
          : null,
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}
