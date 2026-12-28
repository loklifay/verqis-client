import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../domain/server/server_catalog.dart';
import '../../data/platform/platform_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_pick.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_selection_bar.dart';
import '../../shared/widgets/breakpoints.dart';
import '../../shared/widgets/search_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/panes.dart';
import 'active_server_card.dart';
import 'inactive_subscriptions.dart';
import 'liveness_actions.dart';
import 'liveness_providers.dart';
import 'local_session_row.dart';
import 'server_group_actions.dart';
import 'server_favorites.dart';
import 'server_favorites_actions.dart';
import 'server_group_screen.dart';
import '../import/import_actions.dart';
import 'server_shortcuts.dart';
import 'server_list_look_providers.dart';
import 'server_list_row.dart';
import 'server_menu.dart';
import 'servers_list.dart';
import 'servers_providers.dart';
import 'skipped_nodes.dart';

/// The ways people take most, straight from the disc. The source screen
/// behind the first holds them all.
List<AppMenuEntry> _createItems(BuildContext context, WidgetRef ref) {
  final l10n = AppLocalizations.of(context);
  final device = ref.watch(deviceTraitsControllerProvider);
  return [
    AppMenuItem(
      label: l10n.serversAddPaste,
      icon: AppIcons.paste,
      onSelected: () => unawaited(context.push(AppRoutes.setupSource)),
    ),
    if (canScanQrCodes && device.hasCamera)
      AppMenuItem(
        label: l10n.setupSourceQrTitle,
        icon: AppIcons.qrCode,
        onSelected: () => unawaited(context.push(AppRoutes.importQr)),
      ),
    AppMenuItem(
      label: l10n.setupSourceDeployTitle,
      icon: AppIcons.install,
      onSelected: () => unawaited(context.push(AppRoutes.setupCredentials)),
    ),
    const AppMenuDivider(),
    AppMenuItem(
      label: l10n.serverGroupNew,
      icon: AppIcons.group,
      onSelected: () => unawaited(createGroup(context, ref)),
    ),
  ];
}

class ServersScreen extends StatelessWidget {
  const ServersScreen({this.list = false, this.group, super.key});

  static const int searchFrom = 5;

  /// Names the group a [list] shows instead of every server.
  static const String groupParameter = 'group';

  /// Opens beside the server, not as the route's own screen.
  final bool list;

  /// Asked for by the location. The list keeps showing it once the location
  /// moves on to one of its servers.
  final String? group;

  @override
  Widget build(BuildContext context) {
    if (!list && PaneScope.maybeOf(context) != null) {
      return PanePlaceholder(
        icon: AppIcons.server,
        title: AppLocalizations.of(context).serversPaneEmpty,
      );
    }
    return _Servers(list: list, group: group);
  }
}

class _Servers extends ConsumerStatefulWidget {
  const _Servers({required this.list, required this.group});

  final bool list;
  final String? group;

  @override
  ConsumerState<_Servers> createState() => _ServersState();
}

class _ServersState extends ConsumerState<_Servers> {
  String _query = '';
  String? _group;

  /// The servers picked out for one action. Null outside picking out.
  final ValueNotifier<Set<String>?> _selection = ValueNotifier(null);
  final AppPickAnchor<String> _anchor = AppPickAnchor();
  final ShownServers _shown = ShownServers();

  /// Null while the whole catalog is shown.
  FavoritesScope? _favorites;

  @override
  void initState() {
    super.initState();
    _selection.addListener(_picked);
    _group = widget.group;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(
        ref.read(serverLivenessControllerProvider.notifier).refresh(),
      ),
    );
  }

  @override
  void dispose() {
    _selection
      ..removeListener(_picked)
      ..dispose();
    super.dispose();
  }

  /// The bar counts what is picked, the rows listen for themselves.
  void _picked() => setState(() {});

  void _leaveSelection() => _selection.value = null;

  @override
  void didUpdateWidget(_Servers oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.group case final String group) _group = group;
  }

  void _leaveGroup() {
    setState(() => _group = null);
    if (widget.group != null) context.go(AppRoutes.servers);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(serversControllerProvider).value;
    final group = _group;
    final asked = group == null ? null : state?.catalog.groupWithId(group);
    if (asked != null && asked.isManaged) {
      return ServerGroupScreen(groupId: asked.id, onLeave: _leaveGroup);
    }
    if (asked != null) {
      // A folder opens in place, where the list stands.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _group != asked.id) return;
        setState(() => _group = null);
        unawaited(
          ref.read(openFoldersControllerProvider.notifier).open(asked.id),
        );
      });
    }
    final servers = state?.servers ?? const [];
    final isEmpty = state != null && servers.isEmpty;
    final catalog = state?.catalog;
    final folders = catalog == null
        ? const <ServerGroup>[]
        : favoriteFolders(catalog, servers);
    final favorites = switch ((_favorites, catalog)) {
      (final scope?, final catalog?) => favoritesStanding(
        scope,
        catalog,
        servers,
      ),
      _ => null,
    };
    final favoritesFolder = switch (favorites?.groupId) {
      final String id => catalog?.groupWithId(id),
      null => null,
    };
    final byPing = ref.watch(
      serverListLookControllerProvider.select((look) => look.byPing),
    );
    final searchable = servers.length >= ServersScreen.searchFrom;
    final active = state?.activeServer;
    final card =
        ref.watch(
          serverListLookControllerProvider.select((look) => look.activeCard),
        ) &&
        active != null &&
        !isEmpty;
    final inactive = state == null
        ? const <InactiveGroup>[]
        : inactiveSubscriptions(state.catalog, DateTime.now());

    // Beside the servers a pasted group opens as a folder of this list.
    final skips = widget.list ? ref.watch(importSkipsProvider) : null;

    // The reading-width cap applies to the wide desktop layout only.
    final maxContentWidth = AppLayout.of(context).hasSidebar
        ? AppScreen.defaultContentWidth
        : double.infinity;

    return PopScope(
      canPop: favorites == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _favorites = null);
      },
      child: ServerShortcuts(
        child: AppScreen(
          title: l10n.screenServers,
          showBack: widget.list ? false : null,
          maxContentWidth: maxContentWidth,
          quickActions: [
            if (folders.isNotEmpty)
              favoritesAction(
                context,
                ref,
                folders: folders,
                open: favorites,
                onOpen: (scope) => setState(() => _favorites = scope),
              ),
            if (!isEmpty)
              livenessAction(
                context,
                ref,
                tooltip: l10n.serversCheckLiveness,
                shown: _shown,
              ),
          ],
          create: _selection.value == null
              ? _createItems(context, ref)
              : const <AppMenuEntry>[],
          menu: [
            if (!isEmpty && _selection.value == null)
              AppMenuItem(
                label: l10n.serversSelect,
                icon: AppIcons.check,
                onSelected: () => _selection.value = {},
              ),
            if (servers.length > 1 && _selection.value == null)
              AppMenuItem(
                label: l10n.serverListByPing,
                icon: AppIcons.sortByRate,
                checked: byPing,
                onSelected: () => unawaited(
                  ref
                      .read(serverListLookControllerProvider.notifier)
                      .setByPing(!byPing),
                ),
              ),
          ],
          bottom: switch (_selection.value) {
            final picked? => _SelectionBar(
              onExtend: (step) =>
                  _selection.value = _anchor.extend(picked, step) ?? picked,
              picked: picked,
              onPicked: (ids) => _selection.value = ids,
              onDone: _leaveSelection,
            ),
            null => null,
          },
          edgeToEdge: (context, column, end) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state?.storageFailure case final failure?) ...[
                Padding(
                  padding: column,
                  child: _StorageBanner(failure: failure),
                ),
                SizedBox(height: context.spacing.lg),
              ],
              if (inactive.isNotEmpty) ...[
                Padding(
                  padding: column,
                  child: InactiveSubscriptionsBanner(inactive: inactive),
                ),
                SizedBox(height: context.spacing.lg),
              ],
              if (skips != null) ...[
                Padding(
                  padding: column,
                  child: ImportSkipsCard(
                    nodes: skips.nodes,
                    onClose: () => ref
                        .read(importSkipsProvider.notifier)
                        .take(skips.groupId),
                  ),
                ),
                SizedBox(height: context.spacing.lg),
              ],
              if (searchable) ...[
                Padding(
                  padding: column,
                  child: SearchField(
                    hint: l10n.serversSearchHint,
                    query: _query,
                    onQuery: (value) => setState(() => _query = value),
                  ),
                ),
                SizedBox(height: context.spacing.md),
              ],
              if (favorites != null) ...[
                Padding(
                  padding: column,
                  child: FavoritesStrip(
                    folder: favoritesFolder,
                    onClose: () => setState(() => _favorites = null),
                  ),
                ),
                SizedBox(height: context.spacing.md),
              ],
              if (isEmpty)
                Padding(
                  padding: column + end,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppEmptyState(
                        icon: AppIcons.server,
                        title: l10n.serversEmptyTitle,
                        message: l10n.serversEmptyMessage,
                        actionLabel: l10n.serversAdd,
                        onAction: () => context.push(AppRoutes.setupSource),
                      ),
                      if (ref.watch(localSessionSupportedProvider)) ...[
                        SizedBox(height: context.spacing.lg),
                        const LocalSessionRow(live: true),
                      ],
                    ],
                  ),
                )
              else ...[
                if (card) ...[
                  Padding(
                    padding: rowsPadding(context, column),
                    child: ActiveServerCard(server: active),
                  ),
                  SizedBox(height: context.spacing.sm),
                ],
                Expanded(
                  child: ServersList(
                    query: searchable ? _query : '',
                    padding: rowsPadding(context, column) + end,
                    selection: _selection,
                    anchor: _anchor,
                    shown: _shown,
                    favorites: favorites,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// What picked-out servers can do together. A subscription's servers come
/// and go with it, so they only take the star.
class _SelectionBar extends ConsumerWidget {
  const _SelectionBar({
    required this.picked,
    required this.onPicked,
    required this.onDone,
    required this.onExtend,
  });

  final Set<String> picked;
  final ValueChanged<Set<String>> onPicked;
  final VoidCallback onDone;
  final ValueChanged<int> onExtend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(serversControllerProvider).value;
    final catalog = state?.catalog;
    final servers = state?.servers ?? const [];
    final ordered = [
      for (final id in catalog?.serverIds ?? const <String>[])
        if (picked.contains(id)) id,
    ];
    final own = [
      for (final id in ordered)
        if (!(catalog?.groupOf(id)?.isManaged ?? false)) id,
    ];
    final grouped = [
      for (final id in ordered)
        if (catalog?.groupOf(id) case final group?) (group: group, id: id),
    ];
    final starred =
        grouped.isNotEmpty &&
        grouped.every((entry) => entry.group.pinned.contains(entry.id));

    VoidCallback? acting(List<String> ids, Future<void> Function() act) =>
        ids.isEmpty ? null : () => unawaited(act());
    final measuring = ref.watch(
      serverLivenessControllerProvider.select((state) => state.running),
    );

    return AppSelectionBar(
      count: picked.length,
      onSelectAll: () => onPicked({for (final server in servers) server.id}),
      actions: [
        AppSelectionAction(
          icon: AppIcons.measure,
          label: l10n.serverMeasure,
          onPressed: picked.isEmpty || measuring
              ? null
              : () {
                  unawaited(measureLiveness(context, only: {...picked}));
                  onDone();
                },
        ),
        AppSelectionAction(
          icon: AppIcons.addGroup,
          label: l10n.serversGroupSelected,
          onPressed: acting(own, () async {
            if (await groupServers(context, ref, own) != null) onDone();
          }),
        ),
        AppSelectionAction(
          icon: AppIcons.group,
          label: l10n.serverMenuMoveToGroup,
          onPressed: acting(
            own,
            () => showMoveServersSheet(context, ref, own, onMoved: onDone),
          ),
        ),
        AppSelectionAction(
          icon: AppIcons.favorite,
          label: starred ? l10n.serverFavoriteRemove : l10n.serverFavoriteAdd,
          onPressed: grouped.isEmpty
              ? null
              : () => unawaited(
                  ref
                      .read(serversControllerProvider.notifier)
                      .setPinnedAll(picked, pinned: !starred),
                ),
        ),
        AppSelectionAction(
          icon: AppIcons.delete,
          label: l10n.commonDelete,
          danger: true,
          onPressed: acting(own, () async {
            final gone = [
              for (final server in servers)
                if (own.contains(server.id)) server,
            ];
            if (await deleteServers(context, ref, gone)) onDone();
          }),
        ),
      ],
      onClose: onDone,
      onExtend: onExtend,
    );
  }
}

/// Offers a reset only when the key is gone, not for a locked keystore. The
/// reset itself is held on the application screen, where its outcome unfolds.
class _StorageBanner extends ConsumerWidget {
  const _StorageBanner({required this.failure});

  final AppFailure failure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final lost = failure == const StorageFailure(StorageFailureReason.lost);
    final (title, message) = switch (failure) {
      StorageFailure(reason: StorageFailureReason.lost) => (
        l10n.serversStorageLostTitle,
        l10n.serversStorageLostMessage,
      ),
      StorageFailure(reason: StorageFailureReason.unreadable) => (
        l10n.serversStorageUnreadableTitle,
        l10n.serversStorageDamagedMessage,
      ),
      _ => (
        l10n.serversStorageUnreadableTitle,
        l10n.serversStorageUnreadableMessage,
      ),
    };

    return AppBanner(
      kind: AppMessageKind.error,
      title: title,
      message: message,
      action: lost
          ? AppButton(
              label: l10n.commonReset,
              variant: AppButtonVariant.text,
              onPressed: () =>
                  GoRouter.of(context)
                      .openSetting(SettingLink.applicationReset),
            )
          : null,
    );
  }
}
