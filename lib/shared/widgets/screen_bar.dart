import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/glass_look.dart';
import 'app_create_button.dart';
import 'app_glyph_button.dart';
import 'app_hold_fan.dart';
import '../icons/app_icons.dart';
import 'app_menu.dart';
import 'app_surface.dart';

/// A screen's own action that a phone held upright finds beside the floating
/// bar rather than in the header.
final class AppScreenAction {
  const AppScreenAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.busy = false,
    this.marked = false,
    this.fan,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  /// Turns while the work runs and takes no second press meanwhile.
  final bool busy;

  /// A dot on the glyph: what it opens is narrowing something, as a filter.
  final bool marked;

  /// Where a hold on it leads, beside what a press does.
  final AppFan? fan;
}

/// What the current screen puts beside the floating bar.
final class BarOffer {
  const BarOffer({
    this.actions = const <AppScreenAction>[],
    this.create = const <AppMenuEntry>[],
  });

  final List<AppScreenAction> actions;
  final List<AppMenuEntry> create;

  bool get isEmpty => actions.isEmpty && create.isEmpty;
}

/// Where the current screen leaves its offer for the floating bar, which it
/// does not draw itself.
class BarBoard extends ChangeNotifier {
  Object? _owner;
  BarOffer? _offer;
  bool _scheduled = false;
  bool _disposed = false;

  BarOffer? get offer => _offer;

  void put(Object owner, BarOffer offer) {
    _owner = owner;
    _offer = offer;
    _changed();
  }

  /// Only the owner's own offer: a screen pushed over this one may have put
  /// its offer already.
  void withdraw(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _offer = null;
    _changed();
  }

  /// Offers come from a build and withdrawals from a dispose, where no listener
  /// may rebuild.
  void _changed() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        if (!_disposed) notifyListeners();
      })
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class BarBoardScope extends InheritedWidget {
  const BarBoardScope({
    required this.board,
    required this.room,
    required super.child,
    super.key,
  });

  final BarBoard board;

  /// How wide an offer may be beside the bar. A wider one stays in its screen's
  /// header.
  final double room;

  static BarBoard? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<BarBoardScope>()?.board;

  static double roomOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BarBoardScope>()?.room ??
      double.infinity;

  @override
  bool updateShouldNotify(BarBoardScope oldWidget) =>
      board != oldWidget.board || room != oldWidget.room;
}

class ScreenBarBlock extends StatelessWidget {
  const ScreenBarBlock({required this.offer, super.key});

  static double widthOf(BarOffer offer) =>
      AppCreateButton.diameter *
      (offer.actions.length + (offer.create.isEmpty ? 0 : 1));

  final BarOffer offer;

  @override
  Widget build(BuildContext context) => AppSurface(
    color: context.colors.surfaceRaised,
    borderRadius: context.radii.pillAll,
    floating: true,
    part: GlassPart.bars,
    child: Material(
      type: MaterialType.transparency,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final action in offer.actions)
            ScreenActionButton(action: action),
          if (offer.create.isNotEmpty) AppCreateButton(items: offer.create),
        ],
      ),
    ),
  );
}

/// One round target, the same beside the bar and in the header.
class ScreenActionButton extends StatelessWidget {
  const ScreenActionButton({
    required this.action,
    this.iconSize = AppIconSize.md,
    super.key,
  });

  final AppScreenAction action;

  /// The header draws its glyphs larger than the bar.
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final fan = action.fan;
    if (fan == null || action.busy || action.onPressed == null) {
      return _button(context, null);
    }
    return AppHoldFan(
      fan: fan,
      icon: action.icon,
      builder: (context, openMenu) => _button(context, (fan, openMenu)),
    );
  }

  /// A hold belongs to the fan, so the tooltip shows on hover alone.
  Widget _button(BuildContext context, (AppFan, VoidCallback)? menu) {
    final colors = context.colors;
    final onPressed = action.busy ? null : action.onPressed;
    return Tooltip(
      message: action.tooltip,
      triggerMode: menu == null ? null : TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        onLongPress: menu?.$2,
        customSemanticsActions: switch (menu) {
          (final fan, final openMenu) => {
            CustomSemanticsAction(label: fan.menuLabel): openMenu,
          },
          null => null,
        },
        child: action.busy
            ? SizedBox.square(
                dimension: AppCreateButton.diameter,
                child: Center(
                  child: SizedBox.square(
                    dimension: iconSize,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.accentText,
                    ),
                  ),
                ),
              )
            : Badge(
                isLabelVisible: action.marked,
                smallSize: 8,
                backgroundColor: colors.accent,
                child: AppGlyphButton(
                  icon: action.icon,
                  size: iconSize,
                  extent: AppCreateButton.diameter,
                  color: onPressed == null
                      ? colors.textMuted
                      : colors.textPrimary,
                  onPressed: onPressed,
                  tooltip: null,
                ),
              ),
      ),
    );
  }
}
