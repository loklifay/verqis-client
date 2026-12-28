import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/geo/country_names.dart';
import '../../domain/server/local_session.dart';

import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../l10n/app_localizations.dart';
import '../home/connection_providers.dart';
import '../home/selector_line.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import 'foreign_session_line.dart';
import 'liveness_actions.dart';
import 'liveness_providers.dart';
import 'local_session_row.dart';
import 'ping_order.dart';
import 'protocol_choice.dart';
import '../icons/chosen_icon_view.dart';
import 'server_labels.dart';
import 'server_shelves.dart';
import 'server_switch.dart';
import 'servers_providers.dart';
import 'dropdown_servers.dart';
import 'home_list_look_providers.dart';
import 'server_list_look_providers.dart';
import '../../domain/settings/home_list_look.dart';
import 'subscription_expiry_line.dart';

class ServerDropdown extends ConsumerStatefulWidget {
  const ServerDropdown({this.openUpwards = false, super.key});

  final bool openUpwards;

  @override
  ConsumerState<ServerDropdown> createState() => _ServerDropdownState();
}

class _ServerDropdownState extends ConsumerState<ServerDropdown> {
  final LayerLink _link = LayerLink();
  final OverlayPortalController _portal = OverlayPortalController();
  final ScrollController _scroll = ScrollController();

  /// Opened groups. Every opening starts with only the one holding the server in use.
  Set<String> _expanded = const {};

  /// The chip each open group has chosen, forgotten when the list closes.
  Map<String, ServerShelf> _shelves = const {};

  /// Asked for on this opening alone, whatever the setting says.
  bool _byPing = false;

  static const double _regularListHeight = 320;

  /// Of the screen, for the list and for the whole of the tall dropdown.
  static const double _tallListShare = 0.55;
  static const double _tallDropdownShare = 0.75;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _activate(Server server) async {
    _portal.hide();
    await switchServer(context, server);
  }

  void _toggle() {
    if (!_portal.isShowing) {
      final snapshot = ref.read(serversControllerProvider).value;
      setState(() {
        _expanded = openFoldersOf(
          ref.read(homeListLookControllerProvider).folders,
          snapshot?.catalog ?? ServerCatalog.empty,
          activeId: snapshot?.activeServer?.id,
          remembered: ref.read(homeListOpenFoldersControllerProvider),
        );
        _shelves = const {};
        _byPing = false;
      });
    }
    _portal.toggle();
  }

  void _sortByPing(List<Server> servers) {
    setState(() => _byPing = true);
    final liveness = ref.read(serverLivenessControllerProvider);
    if (servers.any((server) => liveness.displayOf(server.id) == null)) {
      unawaited(
        measureLiveness(
          context,
          only: {for (final server in servers) server.id},
        ),
      );
    }
  }

  void _flip(String groupId) {
    setState(
      () => _expanded = _expanded.contains(groupId)
          ? {..._expanded}.difference({groupId})
          : {..._expanded, groupId},
    );
    if (ref.read(homeListLookControllerProvider).folders ==
        HomeListFolders.remembered) {
      unawaited(
        ref
            .read(homeListOpenFoldersControllerProvider.notifier)
            .remember(_expanded),
      );
    }
  }

  void _open(String route) {
    _portal.hide();
    unawaited(context.push(route));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(serversControllerProvider);
    final active = state.value?.activeServer;
    final servers = state.value?.servers ?? const <Server>[];
    final names =
        ref
            .watch(
              countryNamesProvider(
                Localizations.localeOf(context).languageCode,
              ),
            )
            .value ??
        CountryNames.none;
    final offersLocalSession = ref.watch(localSessionSupportedProvider);
    final look = ref.watch(homeListLookControllerProvider);
    final alwaysByPing = ref.watch(
      serverListLookControllerProvider.select((look) => look.byPing),
    );
    final byPing = _byPing || alwaysByPing;
    final order = ref.watch(pingOrderProvider);

    final dropdown = LayoutBuilder(
      builder: (context, constraints) => CompositedTransformTarget(
        link: _link,
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (context) {
            final screen = MediaQuery.sizeOf(context).height;
            final tall = look.height == HomeListHeight.tall;
            return _DropdownOverlay(
              link: _link,
              width: constraints.maxWidth,
              maximumHeight: screen * (tall ? _tallDropdownShare : 0.5),
              upwards: widget.openUpwards,
              backing: look.backing,
              onDismiss: _portal.hide,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: DropdownServers(
                      look: look,
                      catalog: state.value?.catalog ?? ServerCatalog.empty,
                      servers: servers,
                      activeId: active?.id,
                      names: names,
                      expanded: _expanded,
                      shelves: _shelves,
                      onFlip: _flip,
                      onShelf: (groupId, shelf) => setState(
                        () => _shelves = {..._shelves, groupId: shelf},
                      ),
                      onActivate: (server) => unawaited(_activate(server)),
                      maximumHeight: tall
                          ? screen * _tallListShare
                          : _regularListHeight,
                      order: byPing ? order : null,
                      scroll: _scroll,
                      tail: offersLocalSession
                          ? LocalSessionRow(beforeTap: _portal.hide)
                          : null,
                    ),
                  ),
                  Divider(height: 1, color: context.colors.surfaceSunken),
                  AppListTile(
                    title: l10n.serversAdd,
                    icon: AppIcons.addServer,
                    onTap: () => _open(AppRoutes.setupSource),
                  ),
                  if (servers.isNotEmpty)
                    AppListTile(
                      title: l10n.screenServers,
                      icon: AppIcons.server,
                      onTap: () => _open(AppRoutes.servers),
                      trailing: servers.length > 1 && !alwaysByPing
                          ? Semantics(
                              toggled: _byPing,
                              child: AppGlyphButton(
                                icon: AppIcons.sortByRate,
                                tooltip: l10n.homeSortByPing,
                                color: _byPing
                                    ? context.colors.accentText
                                    : context.colors.textMuted,
                                onPressed: () => _byPing
                                    ? setState(() => _byPing = false)
                                    : _sortByPing(servers),
                              ),
                            )
                          : null,
                    ),
                ],
              ),
            );
          },
          child: _DropdownField(
            server: active,
            onTap: servers.isEmpty
                ? () => unawaited(context.push(AppRoutes.setupSource))
                : _toggle,
          ),
        ),
      ),
    );
    // Beside the anchor, not under it: the list opens from the field alone.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ProtocolLine(),
        dropdown,
        const ForeignSessionLine(),
        const SubscriptionExpiryLine(),
      ],
    );
  }
}

class _DropdownField extends ConsumerWidget {
  const _DropdownField({required this.server, required this.onTap});

  final Server? server;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final current = server;

    // Alone on the page, it would be read as one with the title of the screen.
    return Semantics(
      container: true,
      button: true,
      label: l10n.homeServerPick,
      child: AppCard(
        onTap: onTap,
        padding: EdgeInsets.symmetric(
          horizontal: spacing.lg,
          vertical: spacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (current?.isLocalSession ?? false)
                  Icon(
                    AppIcons.dpiBypass,
                    size: AppIconSize.md,
                    color: colors.accentText,
                  )
                else
                  ChosenIconView(
                    icon: current?.icon,
                    color: current == null
                        ? colors.textMuted
                        : colors.accentText,
                  ),
                SizedBox(width: spacing.md),
                Expanded(
                  child: current == null
                      ? Text(
                          l10n.homeNoServer,
                          style: context.typography.body.copyWith(
                            color: colors.textSecondary,
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PrivateText(
                              serverTitle(current, l10n),
                              category: ref.serverNamePrivacyOf(current),
                              style: context.typography.body.copyWith(
                                color: colors.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (serverSubtitle(
                                  current,
                                  l10n,
                                  carried: ref.watch(
                                    carriedContainerProvider(current.id),
                                  ),
                                )
                                case (:final label, :final address))
                              _Subtitle(
                                label: label,
                                address: address,
                                privacy: serverSubtitlePrivacy(current),
                              ),
                          ],
                        ),
                ),
                SizedBox(width: spacing.sm),
                Icon(
                  current == null
                      ? AppIcons.forwardOf(Directionality.of(context))
                      : AppIcons.expand,
                  size: AppIconSize.md,
                  color: colors.textMuted,
                ),
              ],
            ),
            // Its own press: it opens the selectors, not the list.
            if (current != null) const SelectorLine(),
          ],
        ),
      ),
    );
  }
}

/// The protocol stays readable when the streamer mode covers the address.
class _Subtitle extends StatelessWidget {
  const _Subtitle({
    required this.label,
    required this.address,
    required this.privacy,
  });

  final String label;
  final String? address;
  final PrivacyCategory? privacy;

  @override
  Widget build(BuildContext context) {
    final style = context.typography.label.copyWith(
      color: context.colors.textSecondary,
    );
    final address = this.address;
    return Row(
      children: [
        Flexible(
          child: Text(label, style: style, overflow: TextOverflow.ellipsis),
        ),
        if (address != null) ...[
          Text(' · ', style: style),
          Flexible(
            child: PrivateText(
              address,
              category: privacy,
              style: style,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ],
    );
  }
}

class _DropdownOverlay extends StatelessWidget {
  const _DropdownOverlay({
    required this.link,
    required this.width,
    required this.maximumHeight,
    required this.upwards,
    required this.backing,
    required this.onDismiss,
    required this.child,
  });

  final LayerLink link;
  final double width;
  final double maximumHeight;
  final bool upwards;
  final HomeListBacking backing;
  final VoidCallback onDismiss;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;

    return Stack(
      children: [
        // A barrier that swallows a tap is a control and needs a name.
        Positioned.fill(
          child: Semantics(
            button: true,
            label: AppLocalizations.of(context).commonClose,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onDismiss,
            ),
          ),
        ),
        CompositedTransformFollower(
          link: link,
          targetAnchor: upwards ? Alignment.topLeft : Alignment.bottomLeft,
          followerAnchor: upwards ? Alignment.bottomLeft : Alignment.topLeft,
          offset: Offset(0, upwards ? -context.spacing.xs : context.spacing.xs),
          child: Align(
            alignment: upwards ? Alignment.bottomLeft : Alignment.topLeft,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: 1),
              duration: motion.menu,
              curve: motion.decelerate,
              builder: (context, value, child) => Opacity(
                opacity: value,
                child: Transform.translate(
                  offset: Offset(0, (1 - value) * (upwards ? 8 : -8)),
                  child: child,
                ),
              ),
              child: SizedBox(
                width: width,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maximumHeight),
                  child: DropdownGround(backing: backing, child: child),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
