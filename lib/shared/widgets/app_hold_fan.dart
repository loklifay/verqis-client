import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_menu.dart';
import 'app_modal.dart';

final class AppFanChoice {
  const AppFanChoice({
    required this.label,
    required this.icon,
    required this.onChosen,
  });

  final String label;
  final IconData icon;

  /// [remember] is whether the finger stayed on it until the ring filled.
  final void Function({required bool remember}) onChosen;
}

/// What a held action fans out, and the menu a key, a right click or a screen
/// reader opens in its place.
final class AppFan {
  const AppFan({
    required this.choices,
    required this.menu,
    required this.menuLabel,
    this.onRingFull,
  });

  /// The choices that stand as bubbles, the rest wait behind «More».
  static const int most = 7;

  /// How long a finger rests on a bubble to have it remembered.
  static const Duration rememberAfter = Duration(seconds: 1);

  final List<AppFanChoice> choices;
  final List<AppMenuEntry> menu;

  /// The name of the screen reader's action that opens [menu].
  final String menuLabel;
  final VoidCallback? onRingFull;
}

/// Opens [AppFan.menu] at the button, for the semantics [AppHoldFan] builds.
typedef AppFanBuilder = Widget Function(
  BuildContext context,
  VoidCallback openMenu,
);

/// A hold on [builder]'s button spreads [fan] in an arc toward the middle of
/// the window. Letting go over a bubble chooses it, anywhere else nothing.
class AppHoldFan extends StatefulWidget {
  const AppHoldFan({
    required this.fan,
    required this.icon,
    required this.builder,
    super.key,
  });

  final AppFan fan;

  /// Drawn where the held button was, above the dimmed window.
  final IconData icon;
  final AppFanBuilder builder;

  @override
  State<AppHoldFan> createState() => _AppHoldFanState();
}

class _AppHoldFanState extends State<AppHoldFan> with TickerProviderStateMixin {
  late final AnimationController _ring = AnimationController(
    vsync: this,
    duration: AppFan.rememberAfter,
  )..addStatusListener(_ringStatus);
  late final AnimationController _spread = AnimationController(vsync: this);
  final ValueNotifier<int?> _hot = ValueNotifier<int?>(null);

  OverlayEntry? _entry;
  List<AppFanChoice> _shown = const [];
  List<Offset> _centers = const [];
  RenderBox? _space;

  @override
  void dispose() {
    _close();
    _ring.dispose();
    _spread.dispose();
    _hot.dispose();
    super.dispose();
  }

  void _ringStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) widget.fan.onRingFull?.call();
  }

  void _openMenu() {
    final anchor = popupRectOf(context);
    if (anchor == null || widget.fan.menu.isEmpty) return;
    ModalAnchors.note(context);
    showAppMenuAt(context: context, anchor: anchor, entries: widget.fan.menu);
  }

  List<AppFanChoice> _bubbles(AppLocalizations l10n) {
    final choices = widget.fan.choices;
    if (choices.length <= AppFan.most) return choices;
    return [
      ...choices.take(AppFan.most),
      AppFanChoice(
        label: l10n.commonMore,
        icon: AppIcons.more,
        onChosen: ({required remember}) => _openMenu(),
      ),
    ];
  }

  void _start(LongPressStartDetails details) {
    final overlay = Overlay.of(context, rootOverlay: true);
    final space = overlay.context.findRenderObject();
    final button = popupRectOf(context);
    if (space is! RenderBox || !space.hasSize || button == null) return;
    _space = space;
    _shown = _bubbles(AppLocalizations.of(context));
    if (_shown.isEmpty) return;
    _centers = fanCenters(
      origin: button.center,
      window: Offset.zero & space.size,
      count: _shown.length,
      bubble: _FanBubble.diameter,
      inset: context.spacing.sm,
    );
    _spread.duration = context.motion.menu;
    unawaited(_spread.forward(from: 0));
    final entry = _entry = OverlayEntry(
      builder: (_) => _FanLayer(
        origin: button.center,
        icon: widget.icon,
        choices: _shown,
        centers: _centers,
        hot: _hot,
        ring: _ring,
        spread: _spread,
        theme: Theme.of(context),
        textDirection: Directionality.of(context),
      ),
    );
    overlay.insert(entry);
    _track(details.globalPosition);
  }

  void _track(Offset global) {
    final space = _space;
    if (space == null) return;
    final at = space.globalToLocal(global);
    int? hot;
    for (final (index, center) in _centers.indexed) {
      if ((center - at).distance <= _FanBubble.diameter / 2 + 8) hot = index;
    }
    if (hot == _hot.value) return;
    _hot.value = hot;
    _ring.reset();
    if (hot != null) unawaited(_ring.forward());
  }

  void _end() {
    final hot = _hot.value;
    // The last frame may draw it full a tick before it is marked complete.
    final remember = _ring.value >= 1;
    final shown = _shown;
    _close();
    if (hot != null) shown[hot].onChosen(remember: remember);
  }

  void _close() {
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
    _space = null;
    _hot.value = null;
    _ring.reset();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.contextMenu): _openMenu,
      const SingleActivator(LogicalKeyboardKey.f10, shift: true): _openMenu,
    },
    child: GestureDetector(
      excludeFromSemantics: true,
      onLongPressStart: _start,
      onLongPressMoveUpdate: (details) => _track(details.globalPosition),
      onLongPressEnd: (_) => _end(),
      onLongPressCancel: _close,
      onSecondaryTap: _openMenu,
      child: widget.builder(context, _openMenu),
    ),
  );
}

/// Where [count] bubbles of [bubble] stand around [origin]: on an arc facing
/// the middle of [window], apart and [inset] inside it. An arc that cannot
/// hold them all without growing past reach leaves the rest to a second one.
@visibleForTesting
List<Offset> fanCenters({
  required Offset origin,
  required Rect window,
  required int count,
  required double bubble,
  required double inset,
}) {
  final toward = window.center - origin;
  final facing = toward.distance == 0
      ? -math.pi / 2
      : math.atan2(toward.dy, toward.dx);
  final step = bubble + inset;
  final room = window.deflate(inset + bubble / 2).inflate(0.5);
  final nearest = bubble * 1.6;
  final farthest = window.shortestSide * 0.75;
  Offset at(double angle, double radius) =>
      origin + Offset(math.cos(angle), math.sin(angle)) * radius;

  // The turn either side of the middle before the arc leaves the room.
  (double, double) arcAt(double radius) {
    double reach(double side) {
      const most = math.pi * 0.45;
      const nudge = math.pi / 90;
      var turned = 0.0;
      while (turned < most &&
          room.contains(at(facing + side * (turned + nudge), radius))) {
        turned += nudge;
      }
      return turned;
    }

    return (facing - reach(-1), facing + reach(1));
  }

  int holds(double radius) {
    final (from, to) = arcAt(radius);
    return ((to - from) * radius / step).floor() + 1;
  }

  List<Offset> spread(double radius, int many) {
    final (from, to) = arcAt(radius);
    final middle = (from + to) / 2;
    final span = many == 1 ? 0.0 : step * (many - 1) / radius;
    return [
      for (var index = 0; index < many; index++)
        () {
          final point = at(
            many == 1 ? middle : middle - span / 2 + span * index / (many - 1),
            radius,
          );
          return Offset(
            point.dx.clamp(room.left, room.right),
            point.dy.clamp(room.top, room.bottom),
          );
        }(),
    ];
  }

  for (var radius = nearest; radius <= farthest; radius += step / 4) {
    if (holds(radius) >= count) return spread(radius, count);
  }
  final centers = <Offset>[];
  var radius = nearest;
  while (centers.length < count) {
    final many = math.min(count - centers.length, holds(radius));
    centers.addAll(spread(radius, many));
    radius += step;
  }
  return centers;
}

class _FanLayer extends StatelessWidget {
  const _FanLayer({
    required this.origin,
    required this.icon,
    required this.choices,
    required this.centers,
    required this.hot,
    required this.ring,
    required this.spread,
    required this.theme,
    required this.textDirection,
  });

  final Offset origin;
  final IconData icon;
  final List<AppFanChoice> choices;
  final List<Offset> centers;
  final ValueListenable<int?> hot;
  final Animation<double> ring;
  final Animation<double> spread;

  /// The overlay stands above the screen's own theme.
  final ThemeData theme;
  final TextDirection textDirection;

  @override
  Widget build(BuildContext context) => Theme(
    data: theme,
    child: Directionality(
      textDirection: textDirection,
      child: Builder(
        builder: (context) {
          final colors = context.colors;
          const held = _FanBubble.diameter * 0.7;
          return IgnorePointer(
            child: Stack(
              children: [
                Positioned.fill(
                  child: FadeTransition(
                    opacity: spread,
                    child: ColoredBox(
                      color: colors.scrim.withValues(alpha: 0.45),
                    ),
                  ),
                ),
                Positioned(
                  left: origin.dx - held / 2,
                  top: origin.dy - held / 2,
                  width: held,
                  height: held,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.accent,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, size: 20, color: colors.onAccent),
                  ),
                ),
                for (final (index, choice) in choices.indexed)
                  AnimatedBuilder(
                    animation: spread,
                    builder: (context, child) {
                      final at =
                          origin +
                          (centers[index] - origin) *
                              Curves.easeOutBack.transform(spread.value);
                      return Positioned(
                        left: at.dx - _FanBubble.diameter / 2,
                        top: at.dy - _FanBubble.diameter / 2,
                        child: child!,
                      );
                    },
                    child: ValueListenableBuilder<int?>(
                      valueListenable: hot,
                      builder: (context, hotIndex, _) => _FanBubble(
                        choice: choice,
                        hot: hotIndex == index,
                        ring: hotIndex == index ? ring : null,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _FanBubble extends StatelessWidget {
  const _FanBubble({required this.choice, required this.hot, this.ring});

  static const double diameter = 64;

  final AppFanChoice choice;
  final bool hot;
  final Animation<double>? ring;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = hot ? colors.onAccent : colors.textPrimary;
    final ring = this.ring;
    return SizedBox.square(
      dimension: diameter,
      child: Stack(
        alignment: Alignment.center,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: hot ? colors.accent : colors.surfaceRaised,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: colors.scrim.withValues(alpha: 0.4),
                  blurRadius: 8,
                ),
              ],
            ),
            child: SizedBox.square(
              dimension: diameter,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: context.spacing.xs),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(choice.icon, size: 18, color: foreground),
                    Text(
                      choice.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: context.typography.label.copyWith(
                        fontSize: 10,
                        color: foreground,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (ring != null)
            SizedBox.square(
              dimension: diameter + 10,
              child: AnimatedBuilder(
                animation: ring,
                builder: (context, _) => CircularProgressIndicator(
                  value: ring.value,
                  strokeWidth: 3,
                  color: colors.accentText,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
