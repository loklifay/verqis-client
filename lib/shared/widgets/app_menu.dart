import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/glass_look.dart';
import '../icons/app_icons.dart';
import 'app_surface.dart';
import 'app_keycap.dart';
import 'app_modal.dart';
import 'focus_ring.dart';

sealed class AppMenuEntry {
  const AppMenuEntry();
}

final class AppMenuItem extends AppMenuEntry {
  const AppMenuItem({
    required this.label,
    required this.onSelected,
    this.icon,
    this.shortcut,
    this.danger = false,
    this.enabled = true,
    this.checked = false,
  });

  final String label;
  final VoidCallback onSelected;
  final IconData? icon;

  final String? shortcut;
  final bool danger;
  final bool enabled;

  /// The option in force among the ones beside it.
  final bool checked;
}

final class AppMenuDivider extends AppMenuEntry {
  const AppMenuDivider();
}

class _OpenMenuIntent extends Intent {
  const _OpenMenuIntent();
}

/// A row pressed through [onTap] takes focus itself, so a keyboard or remote
/// does not pass it by.
class AppMenuAnchor extends StatefulWidget {
  const AppMenuAnchor({
    required this.entries,
    required this.child,
    this.onTap,
    this.opensOnTap = false,
    this.opensOnLongPress = true,
    super.key,
  }) : assert(onTap == null || !opensOnTap);

  final List<AppMenuEntry> entries;
  final Widget child;
  final VoidCallback? onTap;

  /// For a row whose only action is the menu: a press, Enter and a screen
  /// reader's tap open it as a long press does.
  final bool opensOnTap;

  /// Off where a hold lifts the row to drag it, and opens the menu only when
  /// let go in place. A screen reader's long press still opens it.
  final bool opensOnLongPress;

  @override
  State<AppMenuAnchor> createState() => _AppMenuAnchorState();
}

class _AppMenuAnchorState extends State<AppMenuAnchor> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    // An empty menu is a box of padding that has to be dismissed.
    final bool offers = widget.entries.isNotEmpty;
    final opensOnTap = widget.opensOnTap && offers;
    final onTap = opensOnTap ? _openInTheMiddle : widget.onTap;
    // Declared here: the detector's own node would leave the row nameless.
    final anchor = Semantics(
      onTap: onTap,
      onLongPress: offers ? _openInTheMiddle : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: opensOnTap ? null : onTap,
        onTapUp: opensOnTap
            ? (details) => _openAt(details.globalPosition)
            : null,
        onLongPressStart: offers && widget.opensOnLongPress
            ? (details) => _openAt(details.globalPosition)
            : null,
        onSecondaryTapDown: offers
            ? (details) => _openAt(details.globalPosition)
            : null,
        child: widget.child,
      ),
    );
    if (onTap == null) return anchor;

    return FocusRing(
      child: FocusableActionDetector(
        shortcuts: offers
            ? const {
                SingleActivator(LogicalKeyboardKey.contextMenu):
                    _OpenMenuIntent(),
                SingleActivator(LogicalKeyboardKey.f10, shift: true):
                    _OpenMenuIntent(),
              }
            : const {},
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => onTap(),
          ),
          if (offers)
            _OpenMenuIntent: CallbackAction<_OpenMenuIntent>(
              onInvoke: (_) => _openInTheMiddle(),
            ),
        },
        onShowFocusHighlight: (focused) => setState(() => _focused = focused),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            color: _focused ? Theme.of(context).focusColor : null,
            borderRadius: context.radii.mdAll,
          ),
          child: anchor,
        ),
      ),
    );
  }

  void _openAt(Offset at) {
    ModalAnchors.note(context);
    unawaited(showAppMenu(context: context, at: at, entries: widget.entries));
  }

  /// A screen reader's long press names the row, not a point on it.
  void _openInTheMiddle() {
    if (context.findRenderObject() case final RenderBox box when box.hasSize) {
      _openAt(box.localToGlobal(box.size.center(Offset.zero)));
    }
  }
}

Future<void> showAppMenu({
  required BuildContext context,
  required Offset at,
  required List<AppMenuEntry> entries,
}) {
  final point = _toPopupSpace(context, at);
  return _showMenu(
    context: context,
    anchor: Rect.fromLTWH(point.dx, point.dy, 0, 0),
    entries: entries,
    gap: 0,
    alongEnd: false,
    numbered: false,
    barrierColor: Colors.transparent,
  );
}

/// Under [anchor], or over it when the room is above, the two end edges in
/// line. [anchor] is in the popup space, as [popupRectOf] gives it. With
/// [numbered] the digits 1–9 stand on the rows and pick them.
Future<void> showAppMenuAt({
  required BuildContext context,
  required Rect anchor,
  required List<AppMenuEntry> entries,
  bool numbered = false,
  Color barrierColor = Colors.transparent,
}) => _showMenu(
  context: context,
  anchor: anchor,
  entries: entries,
  gap: context.spacing.xs,
  alongEnd: true,
  numbered: numbered,
  barrierColor: barrierColor,
);

Future<void> _showMenu({
  required BuildContext context,
  required Rect anchor,
  required List<AppMenuEntry> entries,
  required double gap,
  required bool alongEnd,
  required bool numbered,
  required Color barrierColor,
}) {
  final motion = context.motion;
  final delegate = _MenuLayoutDelegate(
    anchor: anchor,
    gap: gap,
    alongEnd: alongEnd,
    insets: _popupInsets(context, context.spacing.sm),
    rightToLeft: Directionality.of(context) == TextDirection.rtl,
  );

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: barrierColor,
    transitionDuration: motion.menu,
    pageBuilder: (context, animation, secondaryAnimation) =>
        CustomSingleChildLayout(
          delegate: delegate,
          child: _MenuBody(entries: entries, numbered: numbered),
        ),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: motion.decelerate,
      );
      return FadeTransition(
        opacity: curved,
        // Measured where laid out: the inherited size may not match the route.
        child: LayoutBuilder(
          builder: (context, constraints) => ScaleTransition(
            scale: curved,
            alignment: _originOf(delegate.origin, constraints.biggest),
            child: child,
          ),
        ),
      );
    },
  );
}

/// The root overlay every popup is laid out in. The interface scale stands
/// between it and the window, so a global position is not a position there.
RenderBox? _popupSpace(BuildContext context) {
  final overlay = Navigator.of(
    context,
    rootNavigator: true,
  ).overlay?.context.findRenderObject();
  return overlay is RenderBox && overlay.hasSize ? overlay : null;
}

Offset _toPopupSpace(BuildContext context, Offset global) =>
    _popupSpace(context)?.globalToLocal(global) ?? global;

/// Null while [context] has not been laid out.
Rect? popupRectOf(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero, ancestor: _popupSpace(context)) &
      box.size;
}

/// What a popup keeps clear of: the system bars, a cutout, the keyboard, and
/// [margin] past them.
EdgeInsets _popupInsets(BuildContext context, double margin) {
  final padding = MediaQuery.paddingOf(context);
  final keyboard = MediaQuery.viewInsetsOf(context).bottom;
  return EdgeInsets.fromLTRB(
    padding.left + margin,
    padding.top + margin,
    padding.right + margin,
    math.max(padding.bottom, keyboard) + margin,
  );
}

Alignment _originOf(Offset at, Size area) => area.isEmpty
    ? Alignment.center
    : Alignment((at.dx / area.width) * 2 - 1, (at.dy / area.height) * 2 - 1);

/// Opens away from the anchor as a desktop menu does, and turns to the other
/// side when the first has no room. A box keeps its end edge in line with the
/// menu's, and a menu taller than either side stops short of it on the roomier.
class _MenuLayoutDelegate extends SingleChildLayoutDelegate {
  const _MenuLayoutDelegate({
    required this.anchor,
    required this.gap,
    required this.alongEnd,
    required this.insets,
    required this.rightToLeft,
  });

  final Rect anchor;
  final double gap;
  final bool alongEnd;
  final EdgeInsets insets;
  final bool rightToLeft;

  double get _x => alongEnd == rightToLeft ? anchor.left : anchor.right;

  Offset get origin => Offset(_x, anchor.center.dy);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final loose = BoxConstraints.loose(constraints.biggest).deflate(insets);
    if (anchor.isEmpty) return loose;
    final area = insets.deflateRect(Offset.zero & constraints.biggest);
    final room = math.max(
      area.bottom - anchor.bottom - gap,
      anchor.top - gap - area.top,
    );
    return loose.copyWith(maxHeight: math.max(0, room));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final area = insets.deflateRect(Offset.zero & size);
    return Offset(
      _place(
        _x,
        childSize.width,
        area.left,
        area.right,
        backwards: alongEnd != rightToLeft,
      ),
      _vertical(childSize.height, area),
    );
  }

  double _vertical(double extent, Rect area) {
    final below = anchor.bottom + gap;
    final above = anchor.top - gap - extent;
    if (below + extent <= area.bottom) return math.max(below, area.top);
    if (above >= area.top) return above;
    if (anchor.isEmpty) return math.max(area.top, area.bottom - extent);
    return area.bottom - below >= anchor.top - gap - area.top
        ? below
        : math.max(area.top, above);
  }

  static double _place(
    double at,
    double extent,
    double start,
    double end, {
    bool backwards = false,
  }) {
    final forwardFits = at + extent <= end;
    final backwardFits = at - extent >= start;
    if (forwardFits && !(backwards && backwardFits)) return math.max(at, start);
    if (backwardFits) return at - extent;
    return math.max(start, end - extent);
  }

  @override
  bool shouldRelayout(_MenuLayoutDelegate oldDelegate) =>
      anchor != oldDelegate.anchor ||
      gap != oldDelegate.gap ||
      alongEnd != oldDelegate.alongEnd ||
      insets != oldDelegate.insets ||
      rightToLeft != oldDelegate.rightToLeft;
}

/// A divider separates items: one at an edge or beside another, left by
/// entries a menu leaves out, is dropped.
List<AppMenuEntry> tidyMenuEntries(List<AppMenuEntry> entries) {
  final tidied = <AppMenuEntry>[];
  for (final entry in entries) {
    if (entry is AppMenuDivider &&
        (tidied.isEmpty || tidied.last is AppMenuDivider)) {
      continue;
    }
    tidied.add(entry);
  }
  if (tidied.lastOrNull is AppMenuDivider) tidied.removeLast();
  return tidied;
}

class _MenuBody extends StatelessWidget {
  _MenuBody({required List<AppMenuEntry> entries, required this.numbered})
    : entries = tidyMenuEntries(entries);

  final List<AppMenuEntry> entries;
  final bool numbered;

  static const List<LogicalKeyboardKey> _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final firstItemIndex = entries.indexWhere((entry) => entry is AppMenuItem);
    final items = [
      for (final entry in entries)
        if (entry is AppMenuItem) entry,
    ];

    void pick(AppMenuItem item) {
      if (!item.enabled) return;
      Navigator.of(context).pop();
      item.onSelected();
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
        if (numbered)
          for (var index = 0; index < math.min(items.length, 9); index++)
            SingleActivator(_digits[index]): () => pick(items[index]),
      },
      child: FocusTraversalGroup(
        child: Material(
          color: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          // A shadow would read through glass as a smudge.
          elevation: context.glass == null ? 8 : 0,
          shadowColor: colors.scrim,
          shape: RoundedRectangleBorder(borderRadius: context.radii.mdAll),
          child: AppSurface(
            color: colors.surfaceRaised,
            borderRadius: context.radii.mdAll,
            floating: true,
            part: GlassPart.overlays,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 200, maxWidth: 320),
              child: IntrinsicWidth(
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(spacing.xs),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var index = 0; index < entries.length; index++)
                        switch (entries[index]) {
                          AppMenuDivider() => Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: spacing.xs,
                              horizontal: spacing.sm,
                            ),
                            child: Divider(
                              height: 1,
                              color: colors.surfaceSunken,
                            ),
                          ),
                          final AppMenuItem item => _MenuItemView(
                            item: item,
                            autofocus: index == firstItemIndex,
                            shortcut: numbered && items.indexOf(item) < 9
                                ? '${items.indexOf(item) + 1}'
                                : item.shortcut,
                            onTap: () => pick(item),
                          ),
                        },
                    ],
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

/// Focus fills the row with the theme's focus colour: a ring around a row inset
/// in the card reads as a second card.
class _MenuItemView extends StatelessWidget {
  const _MenuItemView({
    required this.item,
    required this.autofocus,
    required this.shortcut,
    required this.onTap,
  });

  final AppMenuItem item;
  final bool autofocus;
  final String? shortcut;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final foreground = item.danger ? colors.danger : colors.textPrimary;
    final keys = shortcut;
    final icon = item.icon;

    final view = InkWell(
      autofocus: autofocus,
      borderRadius: context.radii.smAll,
      onTap: item.enabled ? onTap : null,
      child: Opacity(
        opacity: item.enabled ? 1 : 0.4,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: spacing.md,
              vertical: spacing.xs,
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: AppIconSize.sm,
                    color: item.danger ? colors.danger : colors.textSecondary,
                  ),
                  SizedBox(width: spacing.md),
                ],
                Expanded(
                  child: Text(
                    item.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.typography.body.copyWith(color: foreground),
                  ),
                ),
                if (keys != null) ...[
                  SizedBox(width: spacing.xl),
                  ExcludeSemantics(
                    child: AppKeycap(label: keys, outlined: true),
                  ),
                ],
                if (item.checked) ...[
                  SizedBox(width: spacing.lg),
                  Icon(
                    AppIcons.check,
                    size: AppIconSize.sm,
                    color: colors.accentText,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return item.checked ? Semantics(selected: true, child: view) : view;
  }
}
