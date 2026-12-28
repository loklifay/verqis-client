import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../../app/desktop/desktop_shell.dart';
import '../../app/desktop/window_title_bar.dart';
import '../../app/navigation_tabs.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/glass_look.dart';
import '../../domain/settings/panel_frame.dart';
import '../../features/settings/profile_draft_leave.dart';
import '../../features/settings/settings_profiles_providers.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_surface.dart';
import 'app_create_button.dart';
import 'app_glyph_button.dart';
import 'app_list_tile.dart';
import 'app_menu.dart';
import 'app_reorder_run.dart';
import 'app_split_divider.dart';
import 'app_tab_look.dart';
import 'screen_bar.dart';
import 'brand_mark.dart';
import 'breakpoints.dart';
import 'focus_ring.dart';
import 'glass_backdrop.dart';
import 'install_bubble.dart';
import 'panes.dart';
import 'tab_reselect.dart';
import 'tab_return.dart';
import 'text_measure.dart';
import 'wallpaper_backdrop.dart';

class AdaptiveScaffold extends ConsumerStatefulWidget {
  const AdaptiveScaffold({
    required this.tabs,
    required this.shell,
    required this.child,
    this.list,
    super.key,
  });

  /// Below this the sidebar shows icons only: at 900 px a 240 px panel takes more
  /// than a quarter of the window.
  static const double railBelow = 1100;

  static const double sidebarWidth = 240;

  /// Keeps the icon inset of an expanded row on both sides, so folding moves no
  /// icon.
  static const double railWidth = 56;

  /// In the order of [shell]'s branches.
  final List<AppTab> tabs;
  final StatefulNavigationShell shell;
  final Widget child;

  /// Shown beside [child] in the [AppLayout.expanded] layout.
  final PaneList? list;

  @override
  ConsumerState<AdaptiveScaffold> createState() => _AdaptiveScaffoldState();
}

class _AdaptiveScaffoldState extends ConsumerState<AdaptiveScaffold> {
  final BarBoard _board = BarBoard();
  final TabReselect _reselect = TabReselect();

  @override
  void dispose() {
    _board.dispose();
    _reselect.dispose();
    super.dispose();
  }

  TabReturns? get _returns => switch (GoRouter.of(context)) {
    final TabReturns returns => returns,
    _ => null,
  };

  /// The origin's stack is still mounted, so switching back shows it as left.
  void _return() {
    final returns = _returns;
    final origin = returns?.tabReturn.value?.origin;
    returns?.tabReturn.value = null;
    final index = origin == null ? -1 : widget.tabs.indexOf(origin);
    if (index >= 0) widget.shell.goBranch(index);
  }

  /// An open tab chosen again goes back to its root, and from its root to the
  /// top.
  void _select(int index) {
    final shell = widget.shell;
    _returns?.tabReturn.value = null;
    if (index != shell.currentIndex) {
      shell.goBranch(index);
      return;
    }
    if (GoRouterState.of(context).uri.path != widget.tabs[index].root) {
      shell.goBranch(index, initialLocation: true);
      return;
    }
    _reselect.ring();
  }

  /// A jump returns to its origin, and another tab's root goes home rather
  /// than out of the app.
  bool _holdsBack(String path) {
    final crossing = _returns?.tabReturn.value;
    if (crossing != null && path == crossing.location) return true;
    final current = widget.shell.currentIndex;
    return current != 0 && path == widget.tabs[current].root;
  }

  /// The press that would close the app over a draft of a profile.
  bool _losesDrafts(String path) =>
      widget.shell.currentIndex == 0 &&
      path == widget.tabs.first.root &&
      ref.read(unappliedDraftsProvider).isNotEmpty;

  Future<void> _leave() async {
    if (await confirmLosingDrafts(ref)) await SystemNavigator.pop();
  }

  bool _back(String path) {
    // Asked before the navigators, so a sheet over the tabs has to be let by.
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    if (!_holdsBack(path)) {
      if (!_losesDrafts(path)) return false;
      unawaited(_leave());
      return true;
    }
    final crossing = _returns?.tabReturn.value;
    if (crossing != null && path == crossing.location) {
      _return();
    } else {
      widget.shell.goBranch(0);
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    final panel = _Panel(
      tabs: widget.tabs,
      current: widget.shell.currentIndex,
      onSelect: _select,
      onMove: (from, to) => unawaited(
        ref.read(navigationTabsControllerProvider.notifier).reorder(from, to),
      ),
    );
    final path = GoRouterState.of(context).uri.path;
    final returns = _returns;
    // What a back at the root does depends on them.
    ref.watch(unappliedDraftsProvider.select((drafts) => drafts.isNotEmpty));
    final layout = AppLayout.of(context);
    final caption = WindowCaptionScope.maybeOf(context);
    final scoped = TabReselectScope(
      reselect: _reselect,
      child: BarBoardScope(
        board: _board,
        room: _FloatingNav.roomBeside(context, tabs: panel.tabs.length),
        child: ColoredBox(
          // A transition that slides one screen off another shows what is behind them.
          color: context.colors.background,
          child: Stack(
            children: [
              switch (layout) {
                AppLayout.expanded => _Framed(
                  panel: panel,
                  forcedRail: false,
                  child: switch (widget.list) {
                    final PaneList list => _Panes(list: list, child: child),
                    null => child,
                  },
                ),
                AppLayout.wide => _Framed(
                  panel: panel,
                  forcedRail:
                      MediaQuery.sizeOf(context).width <
                      AdaptiveScaffold.railBelow,
                  child: child,
                ),
                AppLayout.landscape => _Framed(
                  panel: panel,
                  forcedRail: true,
                  child: child,
                ),
                AppLayout.compact => _BottomBarFrame(
                  board: _board,
                  panel: panel,
                  child: child,
                ),
              },
              if (layout == AppLayout.compact &&
                  caption != null &&
                  !ref.watch(panelFrameControllerProvider).floating)
                _CaptionGround(caption: caption, shown: true),
              const Positioned.fill(
                child: SafeArea(
                  child: Align(
                    alignment: AlignmentDirectional.bottomEnd,
                    child: InstallBubble(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final listened = BackButtonListener(
      onBackButtonPressed: () async => _back(path),
      child: switch (returns) {
        final TabReturns returns => TabReturnScope(
          notifier: returns.tabReturn,
          onReturn: _return,
          child: scoped,
        ),
        null => scoped,
      },
    );
    // With predictive back the system closes the app unless a route claims it.
    Widget claimed() => PopScope<Object?>(
      canPop: !_holdsBack(path) && !_losesDrafts(path),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back(path);
      },
      child: listened,
    );
    return switch (returns) {
      final TabReturns returns => ValueListenableBuilder<TabReturn?>(
        valueListenable: returns.tabReturn,
        builder: (_, _, _) => claimed(),
      ),
      null => claimed(),
    };
  }
}

/// What the panel and the bar both show: the tabs in branch order, how to
/// choose one and how to move one between home and settings.
@immutable
final class _Panel {
  const _Panel({
    required this.tabs,
    required this.current,
    required this.onSelect,
    required this.onMove,
  });

  final List<AppTab> tabs;
  final int current;
  final ValueChanged<int> onSelect;

  /// Counts the optional tabs only.
  final void Function(int from, int to) onMove;

  /// Home first, settings last, and these between.
  List<AppTab> get optional => tabs.sublist(1, tabs.length - 1);
}

class _Framed extends ConsumerWidget {
  const _Framed({
    required this.panel,
    required this.forcedRail,
    required this.child,
  });

  final _Panel panel;
  final bool forcedRail;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final direction = Directionality.of(context);
    final rightToLeft = direction == TextDirection.rtl;
    final rail = forcedRail || ref.watch(sidebarCollapsedControllerProvider);
    // The cutout of a sideways phone is added to the width.
    final padding = MediaQuery.paddingOf(context);
    final frame = ref.watch(panelFrameControllerProvider);
    if (frame.floating) {
      return _FloatingFrame(
        panel: panel,
        frame: frame,
        forcedRail: forcedRail,
        rail: rail,
        cutout: rightToLeft ? padding.right : padding.left,
        child: child,
      );
    }
    final width =
        (rail ? AdaptiveScaffold.railWidth : AdaptiveScaffold.sidebarWidth) +
        (rightToLeft ? padding.right : padding.left);
    final caption = WindowCaptionScope.maybeOf(context);
    final buttonsAbove = caption != null && caption.buttonsAtStart(direction)
        ? caption.buttonsWidth
        : null;
    final buttonsOverrun = buttonsAbove != null && buttonsAbove > width;

    return Stack(
      fit: StackFit.expand,
      children: [
        Row(
          children: [
            _PanelScope(
              child: _Sidebar(
                panel: panel,
                forcedRail: forcedRail,
                rail: rail,
                width: width,
                underButtons: buttonsAbove != null,
                belowCaption: buttonsOverrun,
              ),
            ),
            // The panel owns the inset on its side.
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: !rightToLeft,
                removeRight: rightToLeft,
                child: child,
              ),
            ),
          ],
        ),
        if (caption != null)
          _CaptionGround(
            caption: caption,
            shown: buttonsAbove == null || buttonsOverrun,
          ),
      ],
    );
  }
}

/// The panel as floating pieces over the window's own ground: the mark, the
/// tabs, and settings with quitting. Under glass one wallpaper spans the
/// window, the panel's piece of it drawn here and the screen's by the screen.
class _FloatingFrame extends StatelessWidget {
  const _FloatingFrame({
    required this.panel,
    required this.frame,
    required this.forcedRail,
    required this.rail,
    required this.cutout,
    required this.child,
  });

  final _Panel panel;
  final PanelFrame frame;
  final bool forcedRail;
  final bool rail;

  /// The inset of the panel's side, added to its width.
  final double cutout;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final rightToLeft = Directionality.of(context) == TextDirection.rtl;
    final motion = context.motion;
    final width =
        (rail
            ? AdaptiveScaffold.railWidth + 2 * context.spacing.md
            : AdaptiveScaffold.sidebarWidth) +
        cutout;
    final glass = context.glass != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final span = constraints.biggest;
        Offset at(double start, double extent) =>
            Offset(rightToLeft ? span.width - start - extent : start, 0);
        return TweenAnimationBuilder<double>(
          tween: Tween<double>(end: width),
          duration: motion.sheet,
          curve: motion.standard,
          builder: (context, animated, _) {
            Widget spanned(Offset offset, Widget child) => glass
                ? BackdropSpan(size: span, offset: offset, child: child)
                : child;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: animated,
                  child: spanned(
                    at(0, animated),
                    GlassBackdropScope(
                      backdrop: glass ? const WallpaperBackdrop() : null,
                      child: _PanelScope(
                        child: _FloatingPieces(
                          panel: panel,
                          frame: frame,
                          forcedRail: forcedRail,
                          rail: rail,
                          width: width,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeLeft: !rightToLeft,
                    removeRight: rightToLeft,
                    child: spanned(at(animated, span.width - animated), child),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _FloatingPieces extends ConsumerWidget {
  const _FloatingPieces({
    required this.panel,
    required this.frame,
    required this.forcedRail,
    required this.rail,
    required this.width,
  });

  final _Panel panel;
  final PanelFrame frame;
  final bool forcedRail;
  final bool rail;

  /// The target width: the pieces are laid out at it and clipped while the
  /// panel folds, as the attached panel's rows are.
  final double width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spacing = context.spacing;

    final brand = _FloatingMark(
      rail: rail,
      onToggle: forcedRail
          ? null
          : () => unawaited(
              ref.read(sidebarCollapsedControllerProvider.notifier).toggle(),
            ),
    );
    final tabs = _Piece(
      rail: rail,
      child: _LeadingTabs(panel: panel, rail: rail),
    );
    final bottom = _Piece(
      rail: rail,
      child: _ClosingTabs(panel: panel, rail: rail),
    );
    final gap = SizedBox(height: spacing.md);
    Widget stacked(List<Widget> pieces) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: pieces,
    );
    // Scrolls where a short window cannot hold every piece.
    final slivers = switch (frame) {
      PanelFrame.top => [
        SliverToBoxAdapter(
          child: stacked([brand, gap, tabs, gap, bottom, gap]),
        ),
      ],
      PanelFrame.centre => [
        SliverToBoxAdapter(child: brand),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: spacing.md),
            child: Center(child: stacked([tabs, gap, bottom])),
          ),
        ),
      ],
      PanelFrame.apart || PanelFrame.attached => [
        SliverToBoxAdapter(child: stacked([brand, gap, tabs, gap])),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: spacing.md),
            child: Align(alignment: Alignment.bottomCenter, child: bottom),
          ),
        ),
      ],
    };

    return ClipRect(
      child: OverflowBox(
        alignment: AlignmentDirectional.centerStart,
        minWidth: width,
        maxWidth: width,
        child: SafeArea(
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: CustomScrollView(
              // The screen beside owns the primary controller.
              primary: false,
              slivers: [
                SliverPadding(
                  // The bottom inset belongs to the last piece.
                  padding: EdgeInsets.fromLTRB(
                    spacing.md,
                    spacing.md,
                    spacing.md,
                    0,
                  ),
                  sliver: SliverMainAxisGroup(slivers: slivers),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Piece extends StatelessWidget {
  const _Piece({required this.rail, required this.child});

  final bool rail;
  final Widget child;

  @override
  Widget build(BuildContext context) => AppSurface(
    color: context.colors.surfaceRaised,
    borderRadius: rail ? context.radii.pillAll : context.radii.xlAll,
    floating: true,
    part: GlassPart.bars,
    child: Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: context.spacing.xs),
        child: child,
      ),
    ),
  );
}

/// The mark with the panel's fold beside it, or under it in the rail. There is
/// no fold where the window forces the rail.
class _FloatingMark extends StatelessWidget {
  const _FloatingMark({required this.rail, required this.onToggle});

  final bool rail;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final direction = Directionality.of(context);
    const mark = BrandMark(size: AppIconSize.lg);
    final onToggle = this.onToggle;
    final toggle = onToggle == null
        ? null
        : AppGlyphButton(
            icon: rail
                ? AppIcons.forwardOf(direction)
                : AppIcons.collapsePanelOf(direction),
            size: AppIconSize.sm,
            color: colors.textSecondary,
            tooltip: rail ? l10n.navExpandPanel : l10n.navCollapsePanel,
            onPressed: onToggle,
          );

    return AppSurface(
      color: colors.surfaceRaised,
      borderRadius: context.radii.pillAll,
      floating: true,
      part: GlassPart.bars,
      child: Material(
        type: MaterialType.transparency,
        child: rail
            ? Padding(
                padding: EdgeInsets.only(
                  top: spacing.md,
                  bottom: toggle == null ? spacing.md : 0,
                ),
                child: Column(children: [mark, ?toggle]),
              )
            : Padding(
                padding: EdgeInsetsDirectional.only(
                  start: spacing.lg,
                  end: toggle == null ? spacing.lg : 0,
                ),
                child: SizedBox(
                  height: kMinInteractiveDimension,
                  child: Row(
                    children: [
                      mark,
                      SizedBox(width: spacing.sm),
                      Expanded(
                        child: Text(
                          l10n.appTitle,
                          style: context.typography.title.copyWith(
                            color: colors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ?toggle,
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// The window's own ground under the buttons wherever they stand over a
/// screen, so its wallpaper stops short of them. Over the rail it is lowered
/// in step with the rail's ground.
class _CaptionGround extends StatelessWidget {
  const _CaptionGround({required this.caption, required this.shown});

  final WindowCaptionScope caption;
  final bool shown;

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final colors = context.colors;
    final radius = context.radii.lg;
    final atStart = caption.buttonsAtStart(Directionality.of(context));

    return PositionedDirectional(
      top: 0,
      start: atStart ? 0 : null,
      end: atStart ? null : 0,
      width: caption.buttonsWidth,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: shown ? 1 : 0),
        duration: motion.sheet,
        curve: motion.standard,
        builder: (context, shown, _) {
          final corner = Radius.circular(radius * shown);
          return SizedBox(
            height: WindowTitleBar.height * shown,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadiusDirectional.only(
                  bottomEnd: atStart ? corner : Radius.zero,
                  bottomStart: atStart ? Radius.zero : corner,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The panel's own focus scope. Sharing the screen's, its rows were measured
/// from the screen: the scope's last focused child, which the arrows start
/// from, stayed the route beside the panel, and down from a row left it.
class _PanelScope extends StatefulWidget {
  const _PanelScope({required this.child});

  final Widget child;

  @override
  State<_PanelScope> createState() => _PanelScopeState();
}

class _PanelScopeState extends State<_PanelScope> {
  final FocusScopeNode _scope = FocusScopeNode(
    debugLabel: 'Panel',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FocusScope(node: _scope, child: widget.child);
}

/// Outside the navigator, like the sidebar: opening a screen from the list
/// moves only the screen. Both sides show pieces of one backdrop, and the
/// border between them sets the list's width.
class _Panes extends ConsumerStatefulWidget {
  const _Panes({required this.list, required this.child});

  static const double _divider = 1;

  /// Wider than the drawn line, over both sides of it.
  static const double _grip = 12;

  /// The screen keeps its two section columns beside the widest list.
  static const double _screenAtLeast = 1000;

  final PaneList list;
  final Widget child;

  @override
  ConsumerState<_Panes> createState() => _PanesState();
}

class _PanesState extends ConsumerState<_Panes> {
  /// The width under a dragging pointer, written once the pointer lets go.
  final ValueNotifier<double?> _dragged = ValueNotifier(null);

  @override
  void dispose() {
    _dragged.dispose();
    super.dispose();
  }

  Future<void> _write(int width) =>
      ref.read(paneListWidthControllerProvider.notifier).select(width);

  @override
  Widget build(BuildContext context) {
    final rightToLeft = Directionality.of(context) == TextDirection.rtl;
    final l10n = AppLocalizations.of(context);
    final numbers = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toString(),
    );
    final stored = ref.watch(paneListWidthControllerProvider);

    return LayoutBuilder(
      builder: (context, constraints) {
        // Beside a floating panel the backdrop already spans the window.
        final outer = BackdropSpan.maybeOf(context);
        final local = constraints.biggest;
        final span = outer?.size ?? local;
        final origin = outer?.offset ?? Offset.zero;
        final highest = math.max(
          PaneListWidthController.minimum,
          math.min(
            PaneListWidthController.maximum,
            (local.width - _Panes._divider - _Panes._screenAtLeast).floor(),
          ),
        );
        int clamp(num width) =>
            width.round().clamp(PaneListWidthController.minimum, highest);
        Offset at(double start, double width) =>
            origin +
            Offset(rightToLeft ? local.width - start - width : start, 0);

        return ValueListenableBuilder(
          valueListenable: _dragged,
          builder: (context, dragged, _) {
            final listWidth = (dragged ?? stored.toDouble()).clamp(
              PaneListWidthController.minimum.toDouble(),
              highest.toDouble(),
            );
            final screenStart = listWidth + _Panes._divider;
            return Stack(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: listWidth,
                      child: MediaQuery.removePadding(
                        context: context,
                        removeLeft: rightToLeft,
                        removeRight: !rightToLeft,
                        child: BackdropSpan(
                          size: span,
                          offset: at(0, listWidth),
                          child: PaneScope(
                            root: widget.list.root,
                            list: true,
                            child: widget.list.list,
                          ),
                        ),
                      ),
                    ),
                    ColoredBox(
                      color: context.colors.surface,
                      child: const SizedBox(width: _Panes._divider),
                    ),
                    Expanded(
                      child: MediaQuery.removePadding(
                        context: context,
                        removeLeft: !rightToLeft,
                        removeRight: rightToLeft,
                        child: BackdropSpan(
                          size: span,
                          offset: at(screenStart, local.width - screenStart),
                          child: PaneScope(
                            root: widget.list.root,
                            list: false,
                            child: widget.child,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                PositionedDirectional(
                  start: listWidth + (_Panes._divider - _Panes._grip) / 2,
                  top: 0,
                  bottom: 0,
                  child: AppSplitDivider(
                    width: _Panes._grip,
                    label: l10n.paneListWidth,
                    resetLabel: l10n.paneListWidthReset,
                    value: clamp(listWidth),
                    lowest: PaneListWidthController.minimum,
                    highest: highest,
                    step: 8,
                    valueText: numbers.format,
                    onDrag: (delta) =>
                        _dragged.value = (_dragged.value ?? listWidth) + delta,
                    onRelease: () async {
                      final released = _dragged.value;
                      if (released == null) return;
                      await _write(clamp(released));
                      if (mounted) _dragged.value = null;
                    },
                    onSelect: (width) => _write(clamp(width)),
                    onReset: () => _write(PaneListWidthController.fallback),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _BottomBarFrame extends StatelessWidget {
  const _BottomBarFrame({
    required this.board,
    required this.panel,
    required this.child,
  });

  final BarBoard board;
  final _Panel panel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // The keyboard covers the bar, so it gives up its place.
    if (MediaQuery.viewInsetsOf(context).bottom > 0) return child;

    final media = MediaQuery.of(context);
    // The bar owns the system inset, or the gesture area is counted twice.
    final band = _FloatingNav.heightOf(context) + media.padding.bottom;

    // Floats over the screen and is passed down as padding.
    return Stack(
      fit: StackFit.expand,
      children: [
        MediaQuery(
          data: media.copyWith(
            padding: media.padding.copyWith(bottom: band),
            viewPadding: media.viewPadding.copyWith(bottom: band),
          ),
          child: child,
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _FloatingNav(board: board, panel: panel),
        ),
      ],
    );
  }
}

/// Floats rather than sits on the edge, which on a phone collides with the
/// gesture area.
class _FloatingNav extends StatelessWidget {
  const _FloatingNav({required this.board, required this.panel});

  final BarBoard board;
  final _Panel panel;

  /// What is left beside the tabs at the size of a press.
  static double roomBeside(BuildContext context, {required int tabs}) {
    final spacing = context.spacing;
    final insets = MediaQuery.paddingOf(context);
    return MediaQuery.sizeOf(context).width -
        insets.horizontal -
        2 * spacing.lg -
        tabs * kMinInteractiveDimension -
        2 * spacing.xs -
        spacing.sm;
  }

  /// Excludes the system inset.
  static double heightOf(BuildContext context) {
    final spacing = context.spacing;
    return spacing.sm + _NavIcon.height + spacing.md;
  }

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          spacing.lg,
          spacing.sm,
          spacing.lg,
          spacing.md,
        ),
        child: Center(
          child: LayoutBuilder(
            builder: (context, constraints) => ListenableBuilder(
              listenable: board,
              builder: (context, _) {
                final offer = board.offer;
                final slot = offer == null
                    ? 0.0
                    : spacing.sm + ScreenBarBlock.widthOf(offer);
                // Five tabs and a «+» outgrow a narrow phone, so tabs shrink.
                final iconWidth =
                    ((constraints.maxWidth - slot - 2 * spacing.xs) /
                            panel.tabs.length)
                        .clamp(kMinInteractiveDimension, _NavIcon.fullWidth);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // A new tab count starts at its own width, in step with the slot.
                    TweenAnimationBuilder<double>(
                      key: ValueKey<int>(panel.tabs.length),
                      tween: Tween<double>(end: iconWidth),
                      duration: context.motion.sheet,
                      curve: context.motion.standard,
                      builder: (context, width, _) =>
                          _NavPill(panel: panel, iconWidth: width),
                    ),
                    _ScreenSlot(offer: offer),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _NavPill extends StatelessWidget {
  const _NavPill({required this.panel, required this.iconWidth});

  final _Panel panel;
  final double iconWidth;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final optional = panel.optional;

    Widget icon(int index) {
      final tab = panel.tabs[index];
      return _NavIcon(
        icon: tab.icon,
        label: tab.label(l10n),
        selected: index == panel.current,
        width: iconWidth,
        onTap: () => panel.onSelect(index),
      );
    }

    return AppSurface(
      color: context.colors.surfaceRaised,
      borderRadius: context.radii.pillAll,
      floating: true,
      part: GlassPart.bars,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: spacing.xs),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon(0),
              if (optional.isNotEmpty)
                AppReorderRun(
                  ids: optional,
                  axis: Axis.horizontal,
                  extent: iconWidth,
                  crossExtent: _NavIcon.height,
                  builder: (context, index) => _TabMoves(
                    index: index,
                    count: optional.length,
                    onMove: panel.onMove,
                    child: icon(index + 1),
                  ),
                  lifted: (context, index) => AppTabLift(tab: optional[index]),
                  left: const SizedBox.shrink(),
                  onMove: panel.onMove,
                ),
              icon(panel.tabs.length - 1),
            ],
          ),
        ),
      ),
    );
  }
}

/// Grows beside the bar, so the centred pair slides the bar aside. Keeps the
/// last offer while it folds away, and resizes as another screen offers more.
class _ScreenSlot extends StatefulWidget {
  const _ScreenSlot({required this.offer});

  final BarOffer? offer;

  @override
  State<_ScreenSlot> createState() => _ScreenSlotState();
}

class _ScreenSlotState extends State<_ScreenSlot> {
  BarOffer _shown = const BarOffer();

  @override
  void initState() {
    super.initState();
    _shown = widget.offer ?? _shown;
  }

  @override
  void didUpdateWidget(_ScreenSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    _shown = widget.offer ?? _shown;
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final gap = context.spacing.sm;
    final room = gap + ScreenBarBlock.widthOf(_shown);
    final shown = widget.offer != null;
    final block = ExcludeFocus(
      excluding: !shown,
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: gap),
        child: ScreenBarBlock(offer: _shown),
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: room),
      duration: motion.sheet,
      curve: motion.standard,
      builder: (context, width, child) => TweenAnimationBuilder<double>(
        tween: Tween<double>(end: shown ? 1 : 0),
        duration: motion.sheet,
        curve: motion.standard,
        builder: (context, grown, child) => grown == 0
            ? const SizedBox.shrink()
            : SizedBox(
                width: width * grown,
                height: AppCreateButton.diameter,
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerStart,
                  minWidth: room,
                  maxWidth: room,
                  child: Opacity(
                    opacity: grown,
                    child: Transform.scale(scale: grown, child: child),
                  ),
                ),
              ),
        child: child,
      ),
      child: block,
    );
  }
}

/// A tab moved without a drag: a screen reader's actions, and a menu on a
/// right click or the menu key.
class _TabMoves extends StatelessWidget {
  const _TabMoves({
    required this.index,
    required this.count,
    required this.onMove,
    required this.child,
  });

  final int index;
  final int count;
  final void Function(int from, int to) onMove;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final direction = Directionality.of(context);
    final moves = [
      if (index > 0)
        AppMenuItem(
          label: l10n.appearanceNavigationTowardsHome,
          icon: AppIcons.moveStartOf(direction),
          onSelected: () => onMove(index, index - 1),
        ),
      if (index < count - 1)
        AppMenuItem(
          label: l10n.appearanceNavigationTowardsSettings,
          icon: AppIcons.moveEndOf(direction),
          onSelected: () => onMove(index, index + 1),
        ),
    ];
    if (moves.isEmpty) return child;

    void open(Offset at) =>
        unawaited(showAppMenu(context: context, at: at, entries: moves));

    // One node with the tab's name, or the actions hang on a nameless one.
    return MergeSemantics(
      child: Semantics(
        customSemanticsActions: {
          for (final move in moves)
            CustomSemanticsAction(label: move.label): move.onSelected,
        },
        child: Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.contextMenu): _OpenMovesIntent(),
            SingleActivator(LogicalKeyboardKey.f10, shift: true):
                _OpenMovesIntent(),
          },
          child: Actions(
            actions: {
              _OpenMovesIntent: CallbackAction<_OpenMovesIntent>(
                onInvoke: (_) {
                  if (context.findRenderObject() case final RenderBox box
                      when box.hasSize) {
                    open(box.localToGlobal(box.size.center(Offset.zero)));
                  }
                  return null;
                },
              ),
            },
            child: GestureDetector(
              excludeFromSemantics: true,
              onSecondaryTapDown: (details) => open(details.globalPosition),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _OpenMovesIntent extends Intent {
  const _OpenMovesIntent();
}

class _NavIcon extends StatelessWidget {
  const _NavIcon({
    required this.icon,
    required this.label,
    required this.selected,
    required this.width,
    required this.onTap,
  });

  static const double height = 48;
  static const double fullWidth = 56;

  final IconData icon;
  final String label;
  final bool selected;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: SizedBox(
        width: width,
        height: height,
        child: AppGlyphButton(
          icon: icon,
          color: selected ? colors.accentText : colors.textMuted,
          tooltip: null,
          onPressed: onTap,
        ),
      ),
    );
  }
}

/// No server list here: it lives on the home screen, and a second copy only
/// asks which one to believe.
class _Sidebar extends ConsumerWidget {
  const _Sidebar({
    required this.panel,
    required this.forcedRail,
    required this.rail,
    required this.width,
    required this.underButtons,
    required this.belowCaption,
  });

  final _Panel panel;

  /// Set where the window forces the rail, which hides the toggle.
  final bool forcedRail;

  final bool rail;
  final double width;
  final bool underButtons;

  /// The window buttons above the panel are wider than it.
  final bool belowCaption;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spacing = context.spacing;
    final motion = context.motion;

    return Material(
      type: MaterialType.transparency,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: width),
        duration: motion.sheet,
        curve: motion.standard,
        builder: (context, animated, child) => SizedBox(
          width: animated,
          child: Stack(
            children: [
              Positioned.fill(
                child: _SidebarGround(belowCaption: belowCaption),
              ),
              // `AnimatedSize` asserts on the zero duration of reduced motion.
              ClipRect(
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerStart,
                  minWidth: width,
                  maxWidth: width,
                  child: child,
                ),
              ),
              if (!forcedRail)
                PositionedDirectional(
                  top: 0,
                  bottom: 0,
                  end: 0,
                  child: Center(
                    child: _SidebarToggle(
                      rail: rail,
                      onTap: () => unawaited(
                        ref
                            .read(sidebarCollapsedControllerProvider.notifier)
                            .toggle(),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        child: _CaptionInset(
          keep: underButtons,
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SidebarHeader(rail: rail),
                _LeadingTabs(panel: panel, rail: rail),
                const Spacer(),
                _ClosingTabs(panel: panel, rail: rail),
                SizedBox(height: spacing.sm),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CaptionInset extends StatelessWidget {
  const _CaptionInset({required this.keep, required this.child});

  final bool keep;
  final Widget child;

  @override
  Widget build(BuildContext context) => keep
      ? child
      : WindowCaptionScope.removeFrom(context: context, child: child);
}

/// Starts under the caption where the window buttons, wider than the panel,
/// would otherwise straddle two grounds.
class _SidebarGround extends StatelessWidget {
  const _SidebarGround({required this.belowCaption});

  final bool belowCaption;

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final colors = context.colors;
    final radius = context.radii.lg;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: belowCaption ? 1 : 0),
      duration: motion.sheet,
      curve: motion.standard,
      builder: (context, lowered, _) => Padding(
        padding: EdgeInsets.only(top: WindowTitleBar.height * lowered),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceSunken,
            borderRadius: BorderRadiusDirectional.only(
              topEnd: Radius.circular(radius * lowered),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarHeader extends StatelessWidget {
  const _SidebarHeader({required this.rail});

  final bool rail;

  static const double _markSize = AppIconSize.lg;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final title = context.typography.title;

    return Padding(
      // Wider than a row's icon, so in the rail it is centred on the same axis.
      padding: EdgeInsetsDirectional.fromSTEB(
        rail ? spacing.lg - (_markSize - AppIconSize.md) / 2 : spacing.lg,
        spacing.lg,
        spacing.lg,
        spacing.xl,
      ),
      child: rail
          // Keeps the name's height, or the rows below would move.
          ? SizedBox(
              height: math.max(_markSize, lineHeightOf(context, title)),
              child: const Align(
                alignment: AlignmentDirectional.centerStart,
                child: BrandMark(size: _markSize),
              ),
            )
          : Row(
              children: [
                const BrandMark(size: _markSize),
                SizedBox(width: spacing.sm),
                Expanded(
                  child: Text(
                    AppLocalizations.of(context).appTitle,
                    style: title.copyWith(color: context.colors.textPrimary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
    );
  }
}

/// Flush against the folding edge, taking no room in the column.
class _SidebarToggle extends StatelessWidget {
  const _SidebarToggle({required this.rail, required this.onTap});

  static const double _width = 16;
  static const double _height = 44;

  final bool rail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final direction = Directionality.of(context);
    final label = rail ? l10n.navExpandPanel : l10n.navCollapsePanel;

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: FocusRing(
          borderRadius: BorderRadius.circular(context.radii.sm),
          child: Material(
            color: colors.surface,
            borderRadius: BorderRadiusDirectional.horizontal(
              start: Radius.circular(context.radii.sm),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                width: _width,
                height: _height,
                child: Icon(
                  rail
                      ? AppIcons.forwardOf(direction)
                      : AppIcons.collapsePanelOf(direction),
                  size: AppIconSize.sm,
                  color: colors.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Home and the tabs the user may carry about.
class _LeadingTabs extends StatelessWidget {
  const _LeadingTabs({required this.panel, required this.rail});

  final _Panel panel;
  final bool rail;

  @override
  Widget build(BuildContext context) {
    final optional = panel.optional;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _TabAction(panel: panel, index: 0, rail: rail),
        if (optional.isNotEmpty)
          AppReorderRun(
            ids: optional,
            axis: Axis.vertical,
            extent: AppListTile.heightOf(context),
            builder: (context, index) => _TabMoves(
              index: index,
              count: optional.length,
              onMove: panel.onMove,
              child: _TabAction(panel: panel, index: index + 1, rail: rail),
            ),
            lifted: (context, index) => AppTabLift(tab: optional[index]),
            left: const SizedBox.shrink(),
            onMove: panel.onMove,
          ),
      ],
    );
  }
}

/// The settings and, on a desktop, the way out of the app.
class _ClosingTabs extends ConsumerWidget {
  const _ClosingTabs({required this.panel, required this.rail});

  final _Panel panel;
  final bool rail;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      _TabAction(panel: panel, index: panel.tabs.length - 1, rail: rail),
      if (isDesktopShellSupported)
        _SidebarAction(
          title: AppLocalizations.of(context).navQuit,
          icon: AppIcons.quit,
          rail: rail,
          // Always quits, tray or not: the window's own close button is what hides it.
          onTap: () => unawaited(closeWindow(ref, quit: true)),
        ),
    ],
  );
}

class _TabAction extends StatelessWidget {
  const _TabAction({
    required this.panel,
    required this.index,
    required this.rail,
  });

  final _Panel panel;
  final int index;
  final bool rail;

  @override
  Widget build(BuildContext context) {
    final tab = panel.tabs[index];
    return _SidebarAction(
      title: tab.label(AppLocalizations.of(context)),
      icon: tab.icon,
      rail: rail,
      selected: index == panel.current,
      onTap: () => panel.onSelect(index),
    );
  }
}

/// In the rail the name becomes a tooltip.
class _SidebarAction extends StatelessWidget {
  const _SidebarAction({
    required this.title,
    required this.icon,
    required this.rail,
    required this.onTap,
    this.selected = false,
  });

  final String title;
  final IconData icon;
  final bool rail;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    if (!rail) {
      // The panel lays its rows out at one line's height.
      return AppListTile(
        title: title,
        icon: icon,
        selected: selected,
        oneLine: true,
        onTap: onTap,
      );
    }

    final colors = context.colors;
    return Tooltip(
      message: title,
      child: Semantics(
        button: true,
        selected: selected,
        label: title,
        // Its own material, as the panel's would paint the ink under its ground.
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: context.spacing.sm),
          child: Material(
            type: MaterialType.transparency,
            child: FocusRing(
              child: InkWell(
                onTap: onTap,
                borderRadius: context.radii.mdAll,
                // The inset and height of an expanded row, so folding moves nothing else.
                child: SizedBox(
                  height: AppListTile.heightOf(context),
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: context.spacing.sm,
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Icon(
                        icon,
                        size: AppIconSize.md,
                        color: selected
                            ? colors.accentText
                            : colors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
