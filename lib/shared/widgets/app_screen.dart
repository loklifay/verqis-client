import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'glass_backdrop.dart';
import 'wallpaper_backdrop.dart';
import 'app_create_button.dart';
import 'app_glyph_button.dart';
import 'app_menu.dart';
import 'app_section_columns.dart';
import 'breakpoints.dart';
import 'panes.dart';
import 'screen_bar.dart';
import 'private_text.dart';
import 'smooth_scroll.dart';
import 'tab_reselect.dart';
import 'tab_return.dart';

export 'app_section.dart' show AppSectionHeader;

// Part of the screen's own API: its header and create disc take these.
export 'app_menu.dart' show AppMenuDivider, AppMenuEntry, AppMenuItem;
export 'screen_bar.dart' show AppScreenAction;

class AppScreen extends StatefulWidget {
  const AppScreen({
    required this.title,
    this.child,
    this.slivers,
    this.actions = const <AppScreenAction>[],
    this.menu = const <AppMenuEntry>[],
    this.quickActions = const <AppScreenAction>[],
    this.create = const <AppMenuEntry>[],
    this.scrollable = true,
    this.padding,
    this.bottom,
    this.maxContentWidth = defaultContentWidth,
    this.wide = false,
    this.showBack,
    this.onBack,
    this.titlePrivacy,
    this.subtitle,
    this.leading,
    this.edgeToEdge,
    this.backdrop,
    this.onRefresh,
    super.key,
  });

  /// Lines stop being readable past this width.
  static const double defaultContentWidth = 720;

  /// Null where the screen is titled elsewhere, as the home screen under the
  /// sidebar.
  final String? title;

  /// Exactly one of [child], [slivers] and [edgeToEdge] is given.
  final Widget? child;

  /// For a list that can grow without bound: slivers build only what is visible.
  final List<Widget>? slivers;

  /// The list spans the window so its scrollbar stands on the edge. `column` is
  /// the horizontal padding it applies itself, `end` the bottom inset a list
  /// takes as scroll padding.
  final Widget Function(
    BuildContext context,
    EdgeInsets column,
    EdgeInsets end,
  )?
  edgeToEdge;

  /// In the order they matter: past [headerActions] the rest fold into the
  /// three dots, ahead of [menu].
  final List<AppScreenAction> actions;

  /// Behind the three dots in the header.
  final List<AppMenuEntry> menu;

  /// Glyphs the header shows before the three dots.
  static const int headerActions = 2;

  /// Beside the floating bar where there is one, first in the header elsewhere.
  final List<AppScreenAction> quickActions;

  /// Behind an [AppCreateButton], after [quickActions] beside the bar and last
  /// in the header.
  final List<AppMenuEntry> create;

  final bool scrollable;
  final EdgeInsetsGeometry? padding;
  final Widget? bottom;
  final double maxContentWidth;

  /// As wide as two [AppSectionColumns] where they fit, [defaultContentWidth]
  /// where they do not, whether the body splits into them or stays one column.
  /// Takes the place of [maxContentWidth].
  final bool wide;

  /// Defaults to whether the router can go back.
  final bool? showBack;

  /// Shows the back button and takes its press instead of the router.
  final VoidCallback? onBack;

  /// Set where the title is a value, such as a server's name.
  final PrivacyCategory? titlePrivacy;

  /// Under the title: which one the screen is about, where several have a screen
  /// of the same name.
  final String? subtitle;

  final Widget? leading;

  /// Fills the screen behind everything on it, the header included.
  final Widget? backdrop;

  /// Asked by pulling the body down past its top. A touch gesture only: the
  /// screen offers the same as an action for a mouse or a remote.
  final Future<void> Function()? onRefresh;

  @override
  State<AppScreen> createState() => _AppScreenState();
}

class _AppScreenState extends State<AppScreen> {
  final ScrollController _scroll = ScrollController();
  BarBoard? _board;
  TabReselect? _reselect;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reselect = TabReselectScope.maybeOf(context);
    if (reselect == _reselect) return;
    _reselect?.removeListener(_toTop);
    _reselect = reselect?..addListener(_toTop);
  }

  @override
  void dispose() {
    _reselect?.removeListener(_toTop);
    _board?.withdraw(this);
    _scroll.dispose();
    super.dispose();
  }

  /// Only the screen in sight: every tab keeps its top screen mounted.
  void _toTop() {
    if (!mounted || !_scroll.hasClients) return;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    if (!TickerMode.getValuesNotifier(context).value.enabled) return;
    final motion = context.motion;
    if (motion.isInstant) {
      _scroll.jumpTo(0);
      return;
    }
    unawaited(
      _scroll.animateTo(0, duration: motion.screen, curve: motion.standard),
    );
  }

  /// Whether the floating bar shows [AppScreen.quickActions] and
  /// [AppScreen.create] instead of the header.
  bool _offerToBar(BuildContext context) {
    final board = BarBoardScope.maybeOf(context);
    _board = board;
    if (board == null || AppLayout.of(context) != AppLayout.compact) {
      board?.withdraw(this);
      return false;
    }
    // A tab out of sight keeps its screens mounted, so only the current offers.
    final current =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    final offer = BarOffer(actions: widget.quickActions, create: widget.create);
    if (ScreenBarBlock.widthOf(offer) > BarBoardScope.roomOf(context)) {
      board.withdraw(this);
      return false;
    }
    if (current && !offer.isEmpty) {
      board.put(this, offer);
    } else {
      board.withdraw(this);
    }
    return true;
  }

  List<Widget> _ownActions(BuildContext context) {
    final shown = widget.actions.take(AppScreen.headerActions);
    final folded = widget.actions.skip(AppScreen.headerActions).toList();
    final entries = [
      for (final action in folded)
        AppMenuItem(
          label: action.tooltip,
          icon: action.icon,
          enabled: action.onPressed != null && !action.busy,
          onSelected: action.onPressed ?? () {},
        ),
      if (folded.isNotEmpty && widget.menu.isNotEmpty) const AppMenuDivider(),
      ...widget.menu,
    ];
    return [
      for (final action in shown)
        ScreenActionButton(action: action, iconSize: AppIconSize.lg),
      if (entries.isNotEmpty)
        AppMenuButton(
          entries: entries,
          tooltip: AppLocalizations.of(context).commonMore,
        ),
    ];
  }

  Widget _body(EdgeInsetsGeometry padding) {
    final onRefresh = widget.onRefresh;
    final body = _scrolling(
      padding,
      onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
    );
    if (onRefresh == null || !widget.scrollable) return body;
    return RefreshIndicator(
      onRefresh: onRefresh,
      color: context.colors.accentText,
      backgroundColor: context.colors.surfaceRaised,
      child: body,
    );
  }

  /// [physics] lets a body shorter than the screen be pulled past its top.
  Widget _scrolling(EdgeInsetsGeometry padding, ScrollPhysics? physics) {
    final slivers = widget.slivers;
    if (slivers != null) {
      return CustomScrollView(
        controller: _scroll,
        physics: physics,
        slivers: [
          SliverPadding(
            padding: padding,
            sliver: SliverMainAxisGroup(slivers: slivers),
          ),
        ],
      );
    }

    final child = widget.child ?? const SizedBox.shrink();
    if (!widget.scrollable) return Padding(padding: padding, child: child);
    return SingleChildScrollView(
      controller: _scroll,
      physics: physics,
      padding: padding,
      child: SmoothScroll(controller: _scroll, child: child),
    );
  }

  double _contentWidth(double window) {
    if (!widget.wide) return widget.maxContentWidth;
    final spacing = context.spacing;
    final room = math.min(window, AppSectionColumns.maxWidth) - 2 * spacing.lg;
    return room >= 2 * AppSectionColumns.minColumnWidth + spacing.lg
        ? AppSectionColumns.maxWidth
        : AppScreen.defaultContentWidth;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final edgeToEdge = widget.edgeToEdge;
    // Only a screen that scrolls as a whole ends in air, else rows are lost.
    final resolvedPadding =
        widget.padding ??
        EdgeInsets.fromLTRB(
          spacing.lg,
          0,
          spacing.lg,
          widget.scrollable && edgeToEdge == null ? spacing.xl : spacing.sm,
        );
    final bottomBar = widget.bottom;
    final create = widget.create;
    final own = _ownActions(context);
    final actions = _offerToBar(context)
        ? own
        : [
            for (final action in widget.quickActions)
              ScreenActionButton(action: action, iconSize: AppIconSize.lg),
            ...own,
            if (create.isNotEmpty) ...[
              SizedBox(width: spacing.xs),
              AppCreateButton(items: create),
            ],
          ];
    // Scroll padding, so the list passes under the floating bar.
    final systemBottom = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: colors.background,
      body: _Backdrop(
        backdrop: widget.backdrop,
        child: SafeArea(
          bottom: false,
          // Margins keep the scrollbar on the window's edge.
          child: LayoutBuilder(
            builder: (context, constraints) {
              final column = EdgeInsets.symmetric(
                horizontal: math.max(
                  0.0,
                  (constraints.maxWidth - _contentWidth(constraints.maxWidth)) /
                      2,
                ),
              );
              final bodyPadding = bottomBar == null
                  ? resolvedPadding.add(EdgeInsets.only(bottom: systemBottom))
                  : resolvedPadding;
              final body = bodyPadding.resolve(Directionality.of(context));
              return Column(
                children: [
                  Padding(
                    padding: column,
                    child: _ScreenHeader(
                      title: widget.title,
                      titlePrivacy: widget.titlePrivacy,
                      subtitle: widget.subtitle,
                      actions: actions,
                      showBack: widget.showBack,
                      onBack: widget.onBack,
                      leading: widget.leading,
                    ),
                  ),
                  Expanded(
                    child: switch (edgeToEdge) {
                      null => _body(bodyPadding.add(column)),
                      // Inherited on every platform, so a reselect reaches it.
                      final spanning => PrimaryScrollController(
                        controller: _scroll,
                        automaticallyInheritForPlatforms: TargetPlatform.values
                            .toSet(),
                        child: Padding(
                          padding: EdgeInsets.only(top: body.top),
                          child: spanning(
                            context,
                            column +
                                EdgeInsets.only(
                                  left: body.left,
                                  right: body.right,
                                ),
                            EdgeInsets.only(bottom: body.bottom),
                          ),
                        ),
                      ),
                    },
                  ),
                  if (bottomBar != null)
                    Padding(
                      padding: column.add(
                        EdgeInsets.fromLTRB(
                          spacing.lg,
                          0,
                          spacing.lg,
                          spacing.sm + systemBottom,
                        ),
                      ),
                      child: bottomBar,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.backdrop, required this.child});

  final Widget? backdrop;
  final Widget child;

  /// Glass has the wallpaper to show on every screen, not only at home.
  @override
  Widget build(BuildContext context) => GlassBackdropScope(
    backdrop: context.glass == null ? backdrop : const WallpaperBackdrop(),
    child: child,
  );
}

/// A screen on its way out keeps the way back it had: its page is gone from
/// the navigator, and asking again would flip the arrow mid-transition.
class _ScreenHeader extends StatefulWidget {
  const _ScreenHeader({
    required this.title,
    required this.titlePrivacy,
    required this.subtitle,
    required this.actions,
    required this.showBack,
    required this.onBack,
    required this.leading,
  });

  final String? title;
  final PrivacyCategory? titlePrivacy;
  final String? subtitle;
  final List<Widget> actions;
  final bool? showBack;
  final VoidCallback? onBack;
  final Widget? leading;

  @override
  State<_ScreenHeader> createState() => _ScreenHeaderState();
}

class _ScreenHeaderState extends State<_ScreenHeader> {
  ({bool shown, VoidCallback? onBack})? _back;

  ({bool shown, VoidCallback? onBack}) _decide(BuildContext context) {
    final route = ModalRoute.of(context);
    if (!(route?.isActive ?? true)) {
      if (_back case final kept?) return kept;
    }
    final onBack =
        widget.onBack ??
        (widget.showBack == false
            ? null
            : TabReturnScope.of(context, route?.settings.name));
    return _back = (
      shown:
          onBack != null ||
          (widget.showBack ??
              (_hasBelow(context, route) && !PaneScope.opensFromList(context))),
      onBack: onBack,
    );
  }

  /// The router can pop as soon as a screen is pushed over this one, which
  /// would give a tab's root an arrow for the whole transition.
  static bool _hasBelow(BuildContext context, ModalRoute<Object?>? route) =>
      route == null ? GoRouter.of(context).canPop() : !route.isFirst;

  /// Without a back of its own the press is the system back, so a `PopScope`
  /// holding the screen hears it too.
  void _leave(VoidCallback? back) {
    if (back != null) return back();
    unawaited(Router.of(context).routerDelegate.popRoute());
  }

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final (shown: canPop, onBack: back) = _decide(context);
    final titleText = widget.title;
    final actions = widget.actions;
    final titleStyle = context.typography.title.copyWith(
      color: context.colors.textPrimary,
    );
    final subtitle = widget.subtitle;
    final mark = widget.leading;
    if (titleText == null && actions.isEmpty && !canPop && mark == null) {
      return SizedBox(height: spacing.lg);
    }

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        canPop ? spacing.sm : spacing.lg,
        spacing.md,
        spacing.sm,
        spacing.lg,
      ),
      // As tall as a button even without one, so the title never moves.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Row(
          children: [
            if (canPop)
              AppIconButton(
                icon: AppIcons.backOf(Directionality.of(context)),
                onPressed: () => _leave(back),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              ),
            if (mark != null) ...[mark, SizedBox(width: spacing.sm)],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  switch (widget.titlePrivacy) {
                    final PrivacyCategory category => PrivateText(
                      titleText ?? '',
                      category: category,
                      style: titleStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    null => Text(
                      titleText ?? '',
                      style: titleStyle,
                      overflow: TextOverflow.ellipsis,
                    ),
                  },
                  if (subtitle != null)
                    Text(
                      subtitle,
                      style: context.typography.label.copyWith(
                        color: context.colors.textMuted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

class AppIconButton extends StatelessWidget {
  const AppIconButton({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.danger = false,
    this.compact = false,
    super.key,
  });

  final IconData icon;
  final VoidCallback? onPressed;

  /// Required: an icon alone leaves the button nameless to a screen reader.
  final String tooltip;
  final bool danger;

  /// A smaller glyph for a button inside text, with padding that keeps the
  /// target finger-sized.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = compact ? AppIconSize.sm : AppIconSize.lg;
    final padding = compact ? context.spacing.lg : context.spacing.md;
    return AppGlyphButton(
      icon: icon,
      size: size,
      extent: size + padding * 2,
      color: danger ? colors.danger : colors.textPrimary,
      onPressed: onPressed,
      tooltip: tooltip,
    );
  }
}

class AppMenuButton extends StatelessWidget {
  const AppMenuButton({
    required this.entries,
    required this.tooltip,
    super.key,
  });

  final List<AppMenuEntry> entries;
  final String tooltip;

  @override
  Widget build(BuildContext context) => AppIconButton(
    icon: AppIcons.more,
    tooltip: tooltip,
    onPressed: () {
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      unawaited(
        showAppMenu(
          context: context,
          at: box.localToGlobal(box.size.bottomCenter(Offset.zero)),
          entries: entries,
        ),
      );
    },
  );
}
