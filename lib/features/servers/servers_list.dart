import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/text/search_fold.dart';
import '../../data/geo/country_names.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription_view.dart';
import '../../domain/settings/server_list_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/move_undo.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_pick.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/panes.dart';
import '../../shared/widgets/smooth_scroll.dart';
import 'catalog_drag_list.dart';
import 'catalog_rows.dart';
import 'group_list_rows.dart';
import 'jump_to_active.dart';
import 'liveness_providers.dart';
import 'local_session_row.dart';
import 'server_labels.dart';
import 'ping_order.dart';
import 'server_list_look_providers.dart';
import 'server_list_row.dart';
import 'server_menu.dart';
import 'server_search.dart';
import 'server_favorites.dart';
import 'server_shelf_bar.dart';
import 'server_shelves.dart';
import 'server_switch.dart';
import 'servers_providers.dart';
import 'subscription_arrangement.dart';

/// What a search, a filter or a chip left of a list, read when a
/// measurement starts rather than watched.
final class ShownServers {
  /// Null while nothing narrows the list.
  Set<String>? narrowed;
}

/// The top level of the catalog with its folders open in place, or the
/// servers of [groupId]. Under a query every match stands in one list.
class ServersList extends ConsumerStatefulWidget {
  const ServersList({
    this.query = '',
    this.padding = EdgeInsets.zero,
    this.groupId,
    this.header,
    this.selection,
    this.anchor,
    this.shown,
    this.favorites,
    super.key,
  });

  final String query;

  /// Only the starred servers it holds, one flat list as under a search.
  final FavoritesScope? favorites;

  /// Told on every build what the rows leave out.
  final ShownServers? shown;

  /// The servers picked out for one action. Null outside picking out.
  final ValueNotifier<Set<String>?>? selection;

  /// Where a Shift range starts, kept by whoever also extends it by keys.
  final AppPickAnchor<String>? anchor;
  final EdgeInsets padding;
  final String? groupId;

  /// Above the servers of a group, scrolled with them.
  final Widget? header;

  @override
  ConsumerState<ServersList> createState() => _ServersListState();
}

class _ServersListState extends ConsumerState<ServersList> {
  final ScrollController _scroll = ScrollController();
  final JumpTracker _jump = JumpTracker();
  final AppPickAnchor<String> _anchor = AppPickAnchor();

  /// The servers as this view shows them, which a Shift range follows.
  List<String> _order = const [];

  _Picking? get _picking => switch (widget.selection) {
    final selection? => (
      selection: selection,
      pick: (String id, AppPickGesture gesture) => selection.value =
          (widget.anchor ?? _anchor).pick(selection.value, id, gesture, _order),
    ),
    null => null,
  };
  ServerShelf _shelf = const EveryServer();

  @override
  void dispose() {
    _jump.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(serversControllerProvider);
    if (state.isLoading) {
      return Padding(padding: widget.padding, child: const AppBusy());
    }
    final look = ref.watch(serverListLookControllerProvider);
    final servers = state.value?.servers ?? const <Server>[];
    final byId = servers.byId();
    final catalog = state.value?.catalog ?? ServerCatalog.empty;
    final activeId = state.value?.activeServer?.id;
    final query = widget.query.trim();
    final groupId = widget.groupId;

    _jump.activeIndex = -1;
    widget.shown?.narrowed = null;
    final Widget list;
    if (groupId != null) {
      final group = catalog.groupWithId(groupId);
      if (group == null) return const SizedBox.shrink();
      final members = group.pinnedFirst([
        for (final id in group.serverIds) ?byId[id],
      ], (server) => server.id);
      _order = [for (final server in members) server.id];
      if (group.view case final view?) {
        list = _viewed(group, view, members, activeId);
      } else if (group.isManaged) {
        // The source's card says how to fill it, the empty state below speaks of dragging.
        list = _plain([
          if (widget.header case final header?) () => header,
          for (final server in members)
            () => _ServerRow(
              server: server,
              selected: server.id == activeId,
              picking: _picking,
            ),
        ], look);
      } else if (members.isEmpty) {
        return Padding(
          padding: widget.padding,
          child: AppEmptyState(
            icon: AppIcons.group,
            title: l10n.serverGroupEmptyTitle,
            message: l10n.serverGroupEmptyHint,
          ),
        );
      } else {
        list = _arranged(
          rows: [
            for (final (index, server) in members.indexed)
              _serverRow(
                server,
                selected: server.id == activeId,
                parent: group.id,
                indented: false,
                moves: _steps(
                  index,
                  members.length,
                  (to) => _moveServer(server.id, groupId, to),
                ),
              ),
          ],
          catalog: catalog,
          footer: const SizedBox.shrink(),
        );
      }
    } else if (widget.favorites case final scope?) {
      list = _starred(scope, catalog, servers, query, activeId, look);
    } else if (query.isNotEmpty) {
      list = _searched(catalog, servers, query, activeId, look);
    } else {
      list = _topLevel(catalog, servers, activeId);
    }

    final tags = look.skin == ServerListSkin.compact
        ? tagColumnWidth(context, {
            for (final server in servers)
              if (server.defaultContainer case final container?)
                protocolTag(container, l10n),
          })
        : null;
    final withTags = tags == null ? list : TagColumn(width: tags, child: list);
    if (!look.jumpToActive || look.activeCard || activeId == null) {
      return withTags;
    }
    return JumpToActive(
      tracker: _jump,
      controller: _scroll,
      inset: widget.padding.bottom,
      child: withTags,
    );
  }

  Widget _topLevel(ServerCatalog catalog, List<Server> servers, String? id) {
    final open = ref.watch(openFoldersControllerProvider);
    final look = ref.watch(serverListLookControllerProvider);
    final rows = catalogRows(
      catalog,
      servers,
      order: look.byPing ? ref.watch(pingOrderProvider) : null,
      expanded: {
        for (final group in catalog.groups)
          if (!group.isManaged && open.contains(group.id)) group.id,
      },
    );
    _order = [
      for (final row in rows)
        if (row case CatalogServerRow(:final server)) server.id,
    ];
    final groupOf = catalog.groupsByServer();
    final entries = catalog.entries;
    // By row, its index in the stored order. Pinned servers are shown out of it.
    final standsAt = <String, int>{};
    for (final (index, entry) in entries.indexed) {
      switch (entry) {
        case ServerEntry(:final serverId):
          standsAt[_serverKey(serverId)] = index;
        case GroupEntry(:final group):
          standsAt[_groupKey(group.id)] = index;
          if (!open.contains(group.id)) continue;
          for (final (inGroup, id) in group.serverIds.indexed) {
            standsAt[_serverKey(id)] = inGroup;
          }
      }
    }

    final dragRows = <DragListRow>[];
    for (final row in rows) {
      switch (row) {
        case CatalogServerRow(:final server, :final inGroup):
          final parent = inGroup ? groupOf[server.id] : null;
          final length = parent == null
              ? entries.length
              : parent.serverIds.length;
          dragRows.add(
            _serverRow(
              server,
              selected: server.id == id,
              parent: parent?.id,
              indented: inGroup,
              moves: look.byPing
                  ? null
                  : _steps(
                      standsAt[_serverKey(server.id)] ?? -1,
                      length,
                      (to) => _moveServer(server.id, parent?.id, to),
                    ),
            ),
          );
        case CatalogGroupRow(:final group, open: final isOpen):
          final moves = look.byPing
              ? null
              : _steps(
                  standsAt[_groupKey(group.id)] ?? -1,
                  entries.length,
                  (to) => unawaited(
                    ref
                        .read(serversControllerProvider.notifier)
                        .moveGroup(group.id, to),
                  ),
                );
          final holdsActive = group.serverIds.contains(id);
          dragRows.add(
            DragListRow(
              id: _groupKey(group.id),
              isServer: false,
              takesServers: !group.isManaged,
              build: (grip) => group.isManaged
                  ? ManagedGroupListRow(
                      group: group,
                      holdsActive: holdsActive,
                      grip: grip,
                      onMove: moves,
                      onTap: () => context.openFromList(
                        '${AppRoutes.serverGroup}?id=${group.id}',
                      ),
                    )
                  : FolderListRow(
                      group: group,
                      open: isOpen,
                      holdsActive: holdsActive,
                      grip: grip,
                      onMove: moves,
                      onToggle: () => unawaited(
                        ref
                            .read(openFoldersControllerProvider.notifier)
                            .toggle(group.id),
                      ),
                    ),
            ),
          );
        case CatalogShelvesRow():
          break;
      }
    }
    _jump
      ..activeIndex = dragRows.indexWhere(
        (row) => row.id == _serverKey(id ?? ''),
      )
      ..rowCount = dragRows.length;
    if (look.byPing) {
      return _plain([
        for (final (index, row) in dragRows.indexed)
          () => index == _jump.activeIndex
              ? KeyedSubtree(key: _jump.activeKey, child: row.build(null))
              : row.build(null),
        () => const _Footer(words: []),
      ], look);
    }
    return _arranged(
      rows: dragRows,
      catalog: catalog,
      footer: const _Footer(words: []),
    );
  }

  CountryNames get _countryNames =>
      ref
          .watch(
            countryNamesProvider(Localizations.localeOf(context).languageCode),
          )
          .value ??
      CountryNames.none;

  Widget _searched(
    ServerCatalog catalog,
    List<Server> servers,
    String query,
    String? activeId,
    ServerListLook look,
  ) {
    final l10n = AppLocalizations.of(context);
    final names = _countryNames;
    var words = const <String>[];
    var groups = const <ServerGroup>[];
    var found = const <Server>[];
    for (final reading in searchReadings(query)) {
      words = reading.words;
      groups = [
        for (final group in catalog.groups)
          if (holdsWords(group.name, reading.words)) group,
      ];
      // A folder found by its name brings its servers, as opening it would.
      final opened = {
        for (final group in groups)
          if (!group.isManaged) ...group.serverIds,
      };
      found = [
        for (final server in servers)
          if (opened.contains(server.id) ||
              serverMatches(server, reading, names, title: server.name))
            server,
      ];
      if (groups.isNotEmpty || found.isNotEmpty) break;
    }
    final managed = [
      for (final group in groups)
        if (group.isManaged) group,
    ];
    if (managed.isEmpty && found.isEmpty) {
      return Padding(
        padding: widget.padding,
        child: AppEmptyState(
          icon: AppIcons.search,
          title: l10n.commonNothingFound,
        ),
      );
    }
    _order = [for (final server in found) server.id];
    widget.shown?.narrowed = {..._order};
    final groupOf = catalog.groupsByServer();
    return _plain([
      for (final group in managed)
        () => ManagedGroupListRow(
          group: group,
          holdsActive: group.serverIds.contains(activeId),
          onTap: () =>
              context.openFromList('${AppRoutes.serverGroup}?id=${group.id}'),
        ),
      for (final server in found)
        () => _ServerRow(
          server: server,
          picking: _picking,
          selected: server.id == activeId,
          group: groupOf[server.id],
        ),
      () => _Footer(words: words),
    ], look);
  }

  Widget _starred(
    FavoritesScope scope,
    ServerCatalog catalog,
    List<Server> servers,
    String query,
    String? activeId,
    ServerListLook look,
  ) {
    final groupOf = catalog.groupsByServer();
    final found = findServers(
      favoritesIn(scope, catalog, servers),
      query,
      _countryNames,
      titleOf: (server) => server.name,
    );
    _order = [for (final server in found) server.id];
    widget.shown?.narrowed = {..._order};
    if (found.isEmpty) {
      return Padding(
        padding: widget.padding,
        child: AppEmptyState(
          icon: AppIcons.search,
          title: AppLocalizations.of(context).commonNothingFound,
        ),
      );
    }
    return _plain([
      for (final server in found)
        () => _ServerRow(
          server: server,
          picking: _picking,
          selected: server.id == activeId,
          group: scope.groupId == null ? groupOf[server.id] : null,
          favorite: switch (groupOf[server.id]) {
            final group? => (
              on: true,
              onToggle: () => unawaited(
                ref
                    .read(serversControllerProvider.notifier)
                    .setPinned(group.id, server.id, pinned: false),
              ),
            ),
            null => null,
          },
        ),
    ], look);
  }

  /// A group with a view: its order and filters, then the chip chosen here,
  /// which lasts for this visit only.
  Widget _viewed(
    ServerGroup group,
    SubscriptionView view,
    List<Server> members,
    String? activeId,
  ) {
    final l10n = AppLocalizations.of(context);
    final look = ref.watch(serverListLookControllerProvider);
    // Read only where the view orders or filters by it, an answer arrives per server.
    final liveness =
        view.sort == SubscriptionSort.ping ||
            view.sort == SubscriptionSort.country ||
            view.hideSilent ||
            view.hasPingRange
        ? ref.watch(serverLivenessControllerProvider)
        : null;
    final names = _countryNames;
    ServerPlace placeOf(Server server) => placeIn(group, server, names);
    final found = findServers(
      members,
      widget.query,
      names,
      titleOf: (server) => shownName(server.name, view.nameEmoji),
    );
    final arranged = arrangeSubscription(
      found,
      view,
      (server) => (
        ping: liveness?.displayOf(server.id),
        protocol: protocolLabel(server.defaultContainer, l10n),
        country: server.country,
        place: placeOf(server),
      ),
      names: names,
    );
    final byRegion = view.sort == SubscriptionSort.region;
    // By region the favourites head their own section instead.
    final shown = byRegion
        ? arranged
        : group.pinnedFirst(arranged, (server) => server.id);
    final hidden = found.length - shown.length;
    final places = [for (final server in shown) placeOf(server)];
    final shelves = shelvesOf(places);
    final shelf = shelfStanding(_shelf, shelves, places);
    final subshelves = subshelvesOf(shelf, places, names);
    final onShelf = [
      for (final server in shown)
        if (shelf.holds(placeOf(server))) server,
    ];

    Widget row(Server server) => _ServerRow(
      server: server,
      picking: _picking,
      selected: server.id == activeId,
      title: shownName(server.name, view.nameEmoji),
      favorite: (
        on: group.pinned.contains(server.id),
        onToggle: () => unawaited(
          ref
              .read(serversControllerProvider.notifier)
              .setPinned(
                group.id,
                server.id,
                pinned: !group.pinned.contains(server.id),
              ),
        ),
      ),
    );

    final sections = byRegion
        ? sectionsOf(onShelf, placeOf, shelf, names)
        : const <ServerSection<Server>>[];
    _order = byRegion
        ? [
            for (final section in sections)
              for (final server in section.items) server.id,
          ]
        : [for (final server in onShelf) server.id];
    if (onShelf.length < members.length) {
      widget.shown?.narrowed = {for (final server in onShelf) server.id};
    }

    return _plain([
      if (widget.header case final header?) () => header,
      () => _Inset(
        child: ServerShelfBars(
          shelves: shelves,
          subshelves: subshelves,
          chosen: shelf,
          names: names,
          onChosen: (chosen) => setState(() => _shelf = chosen),
        ),
      ),
      if (found.isEmpty)
        () => AppEmptyState(
          icon: AppIcons.search,
          title: l10n.commonNothingFound,
        ),
      if (shelf is AllowlistServers) () => const _Inset(child: AllowlistHint()),
      if (byRegion)
        for (final (:shelf, :items) in sections) ...[
          if (shelf != null)
            () => _Inset(
              child: ServerShelfHeading(
                shelf: shelf,
                count: items.length,
                names: names,
              ),
            ),
          for (final server in items) () => row(server),
        ]
      else
        for (final server in onShelf) () => row(server),
      if (hidden > 0) () => _HiddenByView(count: hidden),
    ], look);
  }

  /// Up and down one place among [length], or null at either end.
  ServerMoves _steps(int at, int length, void Function(int to) move) => (
    up: at > 0 ? () => move(at - 1) : null,
    down: at >= 0 && at < length - 1 ? () => move(at + 1) : null,
  );

  void _moveServer(String id, String? groupId, int index) => unawaited(
    ref.read(serversControllerProvider.notifier).moveServer(id, (
      groupId: groupId,
      index: index,
    )),
  );

  DragListRow _serverRow(
    Server server, {
    required bool selected,
    required String? parent,
    required bool indented,
    required ServerMoves? moves,
  }) => DragListRow(
    id: _serverKey(server.id),
    parent: parent,
    build: (grip) => _ServerRow(
      server: server,
      picking: _picking,
      selected: selected,
      grip: grip,
      indented: indented,
      onMove: moves,
    ),
  );

  /// Where let-go rows land: a group stays at the top level, servers go side
  /// by side, in the order the list shows them, where the row they were let
  /// go on stands.
  void _dropped(
    ServerCatalog catalog,
    List<DragListRow> carried,
    DragListRow target,
    DropZone zone,
  ) {
    final controller = ref.read(serversControllerProvider.notifier);
    final dragged = carried.first;
    final after = zone == DropZone.after;
    final entries = catalog.entries;
    int topIndexOf(DragListRow row) {
      final parent = row.parent;
      final id = parent ?? _idOf(row);
      final isServer = parent == null && row.isServer;
      return entries.indexWhere(
        (entry) => switch (entry) {
          ServerEntry(:final serverId) => isServer && serverId == id,
          GroupEntry(:final group) => !isServer && group.id == id,
        },
      );
    }

    if (!dragged.isServer) {
      final from = topIndexOf(dragged);
      final at = topIndexOf(target);
      if (from < 0 || at < 0) return;
      // Let go among a folder's servers, it lands after the folder.
      var to = at + (after || target.parent != null ? 1 : 0);
      if (from < to) to -= 1;
      if (to == from) return;
      final id = _idOf(dragged);
      unawaited(
        offerMoveBack(
          ref,
          AppLocalizations.of(context),
          count: 1,
          move: controller.moveGroup(id, to),
          back: (from) => controller.moveGroup(id, from),
        ),
      );
      return;
    }

    final moving = {
      for (final row in carried)
        if (row.isServer) _idOf(row),
    };
    final ordered = [
      for (final id in catalog.serverIds)
        if (moving.contains(id)) id,
    ];
    void move(CatalogPlace place) => unawaited(
      offerMoveBack(
        ref,
        AppLocalizations.of(context),
        count: ordered.length,
        move: controller.moveServers(ordered, place),
        back: controller.putServersBack,
      ),
    );

    if (zone == DropZone.into) {
      final group = catalog.groupWithId(_idOf(target));
      if (group == null || group.isManaged) return;
      move((
        groupId: group.id,
        index: group.serverIds.where((id) => !moving.contains(id)).length,
      ));
      return;
    }
    final folder = target.parent;
    if (folder == null && target.takesServers && after) {
      // Under an open folder's own row is the head of that folder.
      final open = ref.read(openFoldersControllerProvider);
      final group = catalog.groupWithId(_idOf(target));
      if (group != null && open.contains(group.id)) {
        move((groupId: group.id, index: 0));
        return;
      }
    }
    if (folder != null) {
      final members = catalog.groupWithId(folder)?.serverIds ?? const [];
      final at = _landingIndex(members, _idOf(target), moving, after: after);
      if (at != null) move((groupId: folder, index: at));
      return;
    }
    final rows = [
      for (final entry in entries)
        switch (entry) {
          ServerEntry(:final serverId) => _serverKey(serverId),
          GroupEntry(:final group) => _groupKey(group.id),
        },
    ];
    final at = _landingIndex(rows, target.id, {
      for (final id in moving) _serverKey(id),
    }, after: after);
    if (at != null) move((groupId: null, index: at));
  }

  Widget _arranged({
    required List<DragListRow> rows,
    required ServerCatalog catalog,
    required Widget footer,
  }) {
    final look = ref.watch(serverListLookControllerProvider);
    return CatalogDragList(
      rows: rows,
      header: widget.groupId == null ? null : widget.header,
      footer: footer,
      controller: _scroll,
      padding: widget.padding,
      intoGroups: widget.groupId == null,
      onDrop: (dragged, target, zone) =>
          _dropped(catalog, dragged, target, zone),
      carries: (lifted) => switch (widget.selection?.value) {
        final picked? when lifted.isServer && picked.contains(_idOf(lifted)) =>
          [for (final id in picked) _serverKey(id)],
        _ => const [],
      },
      onLinger: (group) => unawaited(
        ref.read(openFoldersControllerProvider.notifier).open(_idOf(group)),
      ),
      itemWrapper: (index, row) {
        final divided = look.dividers ? _Divided(child: row) : row;
        return index == _jump.activeIndex
            ? KeyedSubtree(key: _jump.activeKey, child: divided)
            : divided;
      },
    );
  }

  /// A row is made only once it is scrolled to.
  Widget _plain(List<Widget Function()> rows, ServerListLook look) =>
      ListView.builder(
        controller: _scroll,
        padding: widget.padding,
        itemCount: rows.length,
        itemBuilder: (context, index) => SmoothScroll(
          controller: _scroll,
          child: look.dividers ? _Divided(child: rows[index]()) : rows[index](),
        ),
      );
}

const String _serverPrefix = 'server:';
const String _groupPrefix = 'group:';

String _serverKey(String id) => '$_serverPrefix$id';

String _groupKey(String id) => '$_groupPrefix$id';

String _idOf(DragListRow row) =>
    row.id.substring((row.isServer ? _serverPrefix : _groupPrefix).length);

/// Where [target] stands in [list] once [moving] are taken out of it, one
/// further when they go after it. [target] among them gathers them where it
/// stands. Null when [target] is not in [list].
int? _landingIndex(
  List<String> list,
  String target,
  Set<String> moving, {
  required bool after,
}) {
  final at = list.indexOf(target);
  if (at < 0) return null;
  final before = list.take(at).where((id) => !moving.contains(id)).length;
  return moving.contains(target) || !after ? before : before + 1;
}

/// What is not a row keeps the reading inset the rows give up.
class _Inset extends StatelessWidget {
  const _Inset({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
    child: child,
  );
}

/// A hairline under the row, kept clear of the rows' own inset.
class _Divided extends StatelessWidget {
  const _Divided({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      child,
      Padding(
        padding: EdgeInsets.symmetric(horizontal: context.spacing.md),
        child: Divider(height: 1, thickness: 1, color: context.colors.surface),
      ),
    ],
  );
}

/// The serverless session.
class _Footer extends ConsumerWidget {
  const _Footer({required this.words});

  /// Of the search, folded. The session row is matched by its shown name.
  final List<String> words;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ref.watch(localSessionSupportedProvider) &&
            holdsWords(l10n.localSessionName, words))
          const LocalSessionRow(live: true),
      ],
    );
  }
}

/// Picking out on this list: what is picked, and a press on a server.
typedef _Picking = ({
  ValueNotifier<Set<String>?> selection,
  void Function(String id, AppPickGesture gesture) pick,
});

class _ServerRow extends ConsumerWidget {
  const _ServerRow({
    required this.server,
    required this.selected,
    this.picking,
    this.group,
    this.title,
    this.favorite,
    this.grip,
    this.indented = false,
    this.onMove,
  });

  final Server server;
  final bool selected;
  final String? title;
  final ({bool on, VoidCallback onToggle})? favorite;
  final Widget? grip;
  final bool indented;
  final ServerMoves? onMove;

  /// Shown under a search, where the group no longer frames the row.
  final ServerGroup? group;

  final _Picking? picking;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picking = this.picking;
    if (picking == null) return _row(context, ref, null);
    return ValueListenableBuilder<Set<String>?>(
      valueListenable: picking.selection,
      builder: (context, picked, _) => _row(context, ref, picked),
    );
  }

  /// [picked] is null outside picking out, where a tap connects.
  Widget _row(BuildContext context, WidgetRef ref, Set<String>? picked) {
    final pick = picking?.pick;
    return ServerListRow(
      server: server,
      selected: selected,
      group: group,
      title: title,
      favorite: favorite,
      grip: grip,
      indented: indented,
      onMove: onMove,
      picked: picked?.contains(server.id),
      onSelect: pick == null || picked != null
          ? null
          : () => pick(server.id, AppPickGesture.toggle),
      onSettings: server.hasSettings
          ? () => context.openFromList(
              '${AppRoutes.serverDetails}?id=${server.id}',
            )
          : null,
      onTap: () {
        final gesture = appPickGesture();
        if (pick == null || (picked == null && gesture == AppPickGesture.tap)) {
          unawaited(_activate(context, ref));
          return;
        }
        pick(server.id, gesture);
      },
    );
  }

  Future<void> _activate(BuildContext context, WidgetRef ref) async {
    if (selected) {
      if (server.hasSettings) {
        context.openFromList('${AppRoutes.serverDetails}?id=${server.id}');
      }
      return;
    }
    await switchServer(context, server);
  }
}

/// Tells that servers the view hides are still there.
class _HiddenByView extends StatelessWidget {
  const _HiddenByView({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(context.spacing.lg),
    child: Text(
      AppLocalizations.of(context).subscriptionViewHidden(count),
      textAlign: TextAlign.center,
      style: context.typography.label.copyWith(color: context.colors.textMuted),
    ),
  );
}
