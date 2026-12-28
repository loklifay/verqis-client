import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../icons/app_icons.dart';
import 'app_menu.dart';

/// What a drag carries: the lifted row first, then those it gathered.
@immutable
final class AppDragLoad {
  const AppDragLoad({
    required this.items,
    required this.height,
    this.landing = false,
  });

  final List<Object> items;

  /// The room the rows take together, which the list opens for them.
  final double height;

  /// Let go and waiting for the store: the rows keep the places shown, or
  /// they would flash back where they were for a frame or two.
  final bool landing;

  Object get lifted => items.first;
  int get count => items.length;
  bool carries(Object item) => items.contains(item);

  /// The carried items of type [T] that [accepts] takes.
  List<T> taken<T extends Object>(bool Function(T item) accepts) => [
    for (final item in items)
      if (item is T && accepts(item)) item,
  ];
}

/// One drag runs at a time, and its lifted copy lives in the overlay: what it
/// carries and what it is over reach the copy and the rows through here.
abstract final class AppDragStage {
  static final ValueNotifier<AppDragLoad?> load = ValueNotifier(null);

  /// The slot parted for the drag, kept while the drop is stored. The row it
  /// left closes up then.
  static final ValueNotifier<Object?> gap = ValueNotifier(null);

  /// What would take the drag inside.
  static final ValueNotifier<Object?> into = ValueNotifier(null);

  /// Where the lifted copy is, for the rows that fly to it.
  static final ValueNotifier<Offset?> pointer = ValueNotifier(null);

  /// Where the lifted copy was taken, from its top left: a target reads the
  /// pointer as the copy's offset plus this.
  static Offset anchor = Offset.zero;

  static Timer? _landingLimit;

  /// Long enough for any store. A drop that changes nothing ends on it.
  static const Duration _landingWait = Duration(seconds: 1);

  static void begin(
    List<Object> items,
    double height, {
    Offset anchor = Offset.zero,
  }) {
    end();
    AppDragStage.anchor = anchor;
    load.value = AppDragLoad(items: items, height: height);
  }

  /// A row gathered by a tap of the other hand while the drag goes on.
  static void carry(Object item, double height) {
    final current = load.value;
    if (current == null || current.landing || current.carries(item)) return;
    load.value = AppDragLoad(
      items: [...current.items, item],
      height: current.height + height,
    );
    unawaited(HapticFeedback.selectionClick());
  }

  /// Keeps the places shown until [stored] is in.
  static void land(Future<void> stored) {
    final current = load.value;
    if (current == null) return;
    load.value = AppDragLoad(
      items: current.items,
      height: current.height,
      landing: true,
    );
    into.value = null;
    pointer.value = null;
    _landingLimit?.cancel();
    _landingLimit = Timer(_landingWait, end);
    unawaited(
      stored.whenComplete(() {
        if (identical(load.value?.items, current.items)) end();
      }),
    );
  }

  static bool get landing => load.value?.landing ?? false;

  static void end() {
    _landingLimit?.cancel();
    _landingLimit = null;
    load.value = null;
    gap.value = null;
    into.value = null;
    pointer.value = null;
    anchor = Offset.zero;
  }

  static void claim(ValueNotifier<Object?> stage, Object owner) {
    if (stage.value == owner) return;
    stage.value = owner;
    if (stage == into) unawaited(HapticFeedback.selectionClick());
  }

  static void release(ValueNotifier<Object?> stage, Object owner) {
    if (stage.value == owner) stage.value = null;
  }

  /// [image] flies from [from] into the lifted copy and is disposed there.
  static void fly(BuildContext context, ui.Image image, Rect from) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      image.dispose();
      return;
    }
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) => _Flight(
        image: image,
        from: from,
        onDone: () {
          entry
            ..remove()
            ..dispose();
          image.dispose();
        },
      ),
    );
    overlay.insert(entry);
  }
}

/// The row as it is painted, for a copy that looks the same wherever it is
/// shown: rebuilt in the overlay it would lose what the screen provides.
/// Null until the row has been painted as it is now.
ui.Image? appSnapshot(BuildContext context, GlobalKey boundary) {
  final box = boundary.currentContext?.findRenderObject();
  if (box is! RenderRepaintBoundary || !box.hasSize) return null;
  // A release build reads the last painted layer, which is what was on screen.
  var stale = false;
  assert(() {
    stale = box.debugNeedsPaint;
    return true;
  }());
  if (stale) return null;
  return box.toImageSync(pixelRatio: MediaQuery.devicePixelRatioOf(context));
}

/// Takes the snapshot now, or once the frame being built is painted.
/// [onTaken] gets null when even then there is none.
void appSnapshotSoon(
  State state,
  GlobalKey boundary,
  ValueChanged<ui.Image?> onTaken,
) {
  final now = appSnapshot(state.context, boundary);
  if (now != null) {
    onTaken(now);
    return;
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (state.mounted) onTaken(appSnapshot(state.context, boundary));
  });
}

/// The handle every movable row shows at its start.
class AppGripIcon extends StatelessWidget {
  const AppGripIcon({super.key});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: context.spacing.xl + context.spacing.xs,
    child: Icon(
      AppIcons.dragHandle,
      size: AppIconSize.sm,
      color: context.colors.textMuted,
    ),
  );
}

/// A snapshot shown at the size it was taken at.
class _SnapshotView extends StatelessWidget {
  const _SnapshotView({required this.image, required this.size});

  final ValueListenable<ui.Image?> image;
  final Size size;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: size,
    child: ValueListenableBuilder<ui.Image?>(
      valueListenable: image,
      builder: (context, image, _) => image == null
          ? const SizedBox.shrink()
          : RawImage(
              image: image,
              width: size.width,
              height: size.height,
              fit: BoxFit.fill,
            ),
    ),
  );
}

/// A row that moves by the handle at its start. A long press elsewhere or a
/// right click opens [entries], which is how a keyboard or a remote moves it.
/// While another row is carried, a tap here gathers this one into the drag.
class AppDragRow<T extends Object> extends StatefulWidget {
  const AppDragRow({
    required this.data,
    required this.entries,
    required this.builder,
    this.carries,
    this.onTap,
    this.opensOnTap = false,
    this.draggable = true,
    super.key,
  });

  final T data;
  final List<AppMenuEntry> entries;

  /// The row with the handle at its start, or none where it cannot move.
  final Widget Function(BuildContext context, Widget? grip) builder;

  /// What goes with this row when it is lifted, as the selection does.
  /// Only the row itself when null.
  final List<T> Function()? carries;

  final VoidCallback? onTap;

  /// See [AppMenuAnchor.opensOnTap].
  final bool opensOnTap;

  /// Off where the row has nowhere to go, as one a list fills by itself.
  final bool draggable;

  @override
  State<AppDragRow<T>> createState() => _AppDragRowState<T>();
}

class _AppDragRowState<T extends Object> extends State<AppDragRow<T>> {
  final GlobalKey _boundary = GlobalKey();
  final ValueNotifier<ui.Image?> _image = ValueNotifier(null);
  EdgeDraggingAutoScroller? _scroller;
  Size _size = Size.zero;
  Offset _anchor = Offset.zero;

  /// The lifted row stays in its place until its picture is taken.
  bool _captured = false;
  ({Offset at, Duration time})? _tap;

  static const double _scrollSpeed = 20;

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    _forgetImage();
    _image.dispose();
    super.dispose();
  }

  void _forgetImage() {
    _image.value?.dispose();
    _image.value = null;
  }

  void _started() {
    _size = context.size ?? Size.zero;
    _forgetImage();
    _captured = false;
    final data = widget.data;
    final others = widget.carries?.call() ?? const [];
    final items = <Object>[
      data,
      for (final item in others)
        if (item != data) item,
    ];
    AppDragStage.begin(items, _size.height * items.length, anchor: _anchor);
    appSnapshotSoon(this, _boundary, (image) {
      if (AppDragStage.load.value?.lifted != widget.data) {
        image?.dispose();
        return;
      }
      _image.value = image;
      setState(() => _captured = true);
    });
    final scrollable = Scrollable.maybeOf(context);
    _scroller = scrollable == null
        ? null
        : EdgeDraggingAutoScroller(scrollable, velocityScalar: _scrollSpeed);
  }

  /// The lifted copy is as tall as a row: near an edge of the list, the list
  /// moves under it.
  void _moved(DragUpdateDetails details) {
    AppDragStage.pointer.value = details.globalPosition;
    _scroller?.startAutoScrollIfNecessary(
      Rect.fromCenter(
        center: details.globalPosition,
        width: 1,
        height: kMinInteractiveDimension * 2,
      ),
    );
  }

  void _ended() {
    _scroller?.stopAutoScroll();
    _scroller = null;
    _captured = false;
    _forgetImage();
    if (!AppDragStage.landing) AppDragStage.end();
  }

  /// A tap of the other hand, told from a press by how far and how long.
  void _down(PointerDownEvent event) =>
      _tap = (at: event.position, time: event.timeStamp);

  void _up(PointerUpEvent event) {
    final tap = _tap;
    _tap = null;
    if (tap == null) return;
    if ((event.position - tap.at).distance > kTouchSlop) return;
    if (event.timeStamp - tap.time > kLongPressTimeout) return;
    final load = AppDragStage.load.value;
    if (load == null || load.landing || load.lifted is! T) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final image = appSnapshot(context, _boundary);
    if (image != null) {
      AppDragStage.fly(
        context,
        image,
        box.localToGlobal(Offset.zero) & box.size,
      );
    }
    AppDragStage.carry(widget.data, box.size.height);
  }

  @override
  Widget build(BuildContext context) {
    final grip = widget.draggable
        ? AppGripDraggable<T>(
            data: widget.data,
            dragAnchorStrategy: (draggable, context, position) {
              final box = this.context.findRenderObject();
              return _anchor = box is RenderBox
                  ? box.globalToLocal(position)
                  : Offset.zero;
            },
            onDragStarted: _started,
            onDragUpdate: _moved,
            onDragEnd: (_) => _ended(),
            feedback: AppLiftedSnapshot(image: _image, size: () => _size),
            child: const MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: AppGripIcon(),
            ),
          )
        : null;
    final row = AppMenuAnchor(
      entries: widget.entries,
      onTap: widget.onTap,
      opensOnTap: widget.opensOnTap,
      child: RepaintBoundary(
        key: _boundary,
        child: Builder(builder: (context) => widget.builder(context, grip)),
      ),
    );
    return ValueListenableBuilder<AppDragLoad?>(
      valueListenable: AppDragStage.load,
      builder: (context, load, row) {
        final carried = load != null && load.carries(widget.data);
        final lifted = carried && load.lifted == widget.data;
        final hidden = lifted && _captured;
        final gathers =
            load != null &&
            !carried &&
            !load.landing &&
            widget.draggable &&
            load.lifted is T;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppFold(
              folded: carried && (!lifted || load.landing),
              animate: load != null && !load.landing,
              child: Offstage(
                offstage: hidden,
                child: Listener(
                  onPointerDown: gathers ? _down : null,
                  onPointerUp: gathers ? _up : null,
                  child: AbsorbPointer(absorbing: gathers, child: row),
                ),
              ),
            ),
            if (hidden)
              ValueListenableBuilder<Object?>(
                valueListenable: AppDragStage.gap,
                builder: (context, gap, _) => AppDragGap(
                  open: gap == null && !load.landing,
                  height: load.height,
                  animate: !load.landing,
                ),
              ),
          ],
        );
      },
      child: row,
    );
  }
}

/// Nothing until the picture is taken, a frame after the lift at most.
class AppLiftedSnapshot extends StatelessWidget {
  const AppLiftedSnapshot({required this.image, required this.size, super.key});

  final ValueListenable<ui.Image?> image;
  final Size Function() size;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ui.Image?>(
    valueListenable: image,
    builder: (context, picture, _) => picture == null
        ? const SizedBox.shrink()
        : AppLift(
            child: _SnapshotView(image: image, size: size()),
          ),
  );
}

/// The primary button of a mouse, from the first move past the slop: a click
/// stays a click.
class AppMouseDraggable<T extends Object> extends Draggable<T> {
  const AppMouseDraggable({
    required super.child,
    required super.feedback,
    super.data,
    super.childWhenDragging,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
    super.dragAnchorStrategy,
    super.key,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => ImmediateMultiDragGestureRecognizer(
    supportedDevices: const {PointerDeviceKind.mouse},
    allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
  )..onStart = onStart;
}

/// A handle: lifts from the first move past the slop, as a plain [Draggable]
/// does, or from a hold short enough to beat the row's menu.
class AppGripDraggable<T extends Object> extends Draggable<T> {
  const AppGripDraggable({
    required super.child,
    required super.feedback,
    super.data,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
    super.dragAnchorStrategy,
    super.key,
  });

  static final Duration hold = kLongPressTimeout ~/ 2;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => _GripDragRecognizer()..onStart = onStart;
}

class _GripDragRecognizer extends ImmediateMultiDragGestureRecognizer {
  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _GripPointerState(event.position, event.kind, gestureSettings);
}

class _GripPointerState extends MultiDragPointerState {
  _GripPointerState(super.initialPosition, super.kind, super.gestureSettings) {
    _timer = Timer(AppGripDraggable.hold, _held);
  }

  Timer? _timer;
  bool _wasHeld = false;

  void _held() {
    _timer = null;
    _wasHeld = true;
    resolve(GestureDisposition.accepted);
  }

  @override
  void checkForResolutionAfterMove() {
    final delta = pendingDelta;
    if (delta == null ||
        delta.distance <= computeHitSlop(kind, gestureSettings)) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    resolve(GestureDisposition.accepted);
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    _timer?.cancel();
    _timer = null;
    final drag = starter(initialPosition);
    if (drag != null && _wasHeld) {
      unawaited(HapticFeedback.selectionClick());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// A finger or a stylus, after a hold.
class AppHeldDraggable<T extends Object> extends LongPressDraggable<T> {
  const AppHeldDraggable({
    required super.child,
    required super.feedback,
    super.data,
    super.childWhenDragging,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
    super.dragAnchorStrategy,
    super.key,
  });

  @override
  DelayedMultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) =>
      DelayedMultiDragGestureRecognizer(
          delay: delay,
          supportedDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.stylus,
            PointerDeviceKind.invertedStylus,
            PointerDeviceKind.unknown,
          },
        )
        ..onStart = (position) {
          final drag = onStart(position);
          if (drag != null) unawaited(HapticFeedback.selectionClick());
          return drag;
        };
}

/// A row that closes up when it goes with a drag, as its place is left.
class AppFold extends StatelessWidget {
  const AppFold({
    required this.folded,
    required this.animate,
    required this.child,
    super.key,
  });

  final bool folded;
  final bool animate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: folded ? 0 : 1),
      duration: animate ? motion.reorder : Duration.zero,
      curve: motion.standard,
      builder: (context, shown, child) => ClipRect(
        clipBehavior: shown < 1 ? Clip.hardEdge : Clip.none,
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: shown,
          child: Opacity(opacity: shown, child: child),
        ),
      ),
      child: child,
    );
  }
}

/// The copy a drag carries: it rises off the list as it is lifted, stacks
/// the rows it gathered under itself with their count, and sinks with a rim
/// over what would take it inside.
class AppLift extends StatelessWidget {
  const AppLift({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: motion.sheet,
        curve: motion.emphasized,
        builder: (context, rise, lifted) => ValueListenableBuilder<Object?>(
          valueListenable: AppDragStage.into,
          builder: (context, target, lifted) => TweenAnimationBuilder<double>(
            tween: Tween(end: target == null ? 0 : 1),
            duration: motion.reorder,
            curve: motion.standard,
            builder: (context, sink, lifted) => Transform.scale(
              scale: (1 + 0.03 * rise) * (1 - 0.06 * sink),
              child: ValueListenableBuilder<AppDragLoad?>(
                valueListenable: AppDragStage.load,
                builder: (context, load, lifted) => _Stack(
                  count: load?.count ?? 1,
                  rise: rise,
                  sink: sink,
                  child: lifted,
                ),
                child: lifted,
              ),
            ),
            child: lifted,
          ),
          child: lifted,
        ),
        child: child,
      ),
    );
  }
}

class _Stack extends StatelessWidget {
  const _Stack({
    required this.count,
    required this.rise,
    required this.sink,
    required this.child,
  });

  final int count;
  final double rise;
  final double sink;
  final Widget? child;

  static const int _edges = 2;
  static const double _step = 6;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radius = context.radii.mdAll;
    final elevation = 8 * rise * (1 - 0.75 * sink);
    final edges = (count - 1).clamp(0, _edges);
    Widget sheet({required Widget? child, required double lift}) => Material(
      color: colors.surfaceRaised,
      elevation: lift,
      shadowColor: colors.scrim,
      animationDuration: Duration.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: sink == 0
            ? BorderSide.none
            : BorderSide(
                color: colors.accentText.withValues(alpha: sink),
                width: 2,
              ),
      ),
      child: child,
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (var edge = edges; edge > 0; edge--)
          Positioned(
            left: _step * edge,
            right: _step * edge,
            top: _step * edge,
            bottom: -_step * edge,
            child: sheet(child: null, lift: elevation / (edge + 1)),
          ),
        sheet(child: child, lift: elevation),
        if (count > 1)
          PositionedDirectional(
            top: -context.spacing.sm,
            end: -context.spacing.sm,
            child: _Count(count: count),
          ),
      ],
    );
  }
}

/// Bumps as a row joins.
class _Count extends StatelessWidget {
  const _Count({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final motion = context.motion;
    return TweenAnimationBuilder<double>(
      key: ValueKey(count),
      tween: Tween(begin: 1.3, end: 1),
      duration: motion.reorder,
      curve: motion.emphasized,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: Container(
        constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
        padding: EdgeInsets.symmetric(horizontal: context.spacing.sm),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.accent,
          borderRadius: context.radii.pillAll,
        ),
        child: Text(
          '$count',
          style: context.typography.label.copyWith(color: colors.onAccent),
        ),
      ),
    );
  }
}

/// A gathered row on its way into the lifted copy.
class _Flight extends StatefulWidget {
  const _Flight({
    required this.image,
    required this.from,
    required this.onDone,
  });

  final ui.Image image;
  final Rect from;
  final VoidCallback onDone;

  @override
  State<_Flight> createState() => _FlightState();
}

class _FlightState extends State<_Flight> with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_progress.isAnimating || _progress.isCompleted) return;
    _progress.duration = context.motion.sheet;
    unawaited(_progress.forward().whenComplete(widget.onDone));
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = context.motion.standard;
    final from = widget.from;
    final overlay = context.findAncestorRenderObjectOfType<RenderBox>();
    return AnimatedBuilder(
      animation: _progress,
      builder: (context, _) {
        final travel = curve.transform(_progress.value);
        final to = AppDragStage.pointer.value ?? from.center;
        final global = Offset.lerp(from.center, to, travel) ?? to;
        final center = overlay != null && overlay.hasSize
            ? overlay.globalToLocal(global)
            : global;
        return Positioned(
          left: center.dx - from.width / 2,
          top: center.dy - from.height / 2,
          width: from.width,
          height: from.height,
          child: IgnorePointer(
            child: Opacity(
              opacity: 1 - 0.7 * travel,
              child: Transform.scale(
                scale: 1 - 0.6 * travel,
                child: RawImage(image: widget.image, fit: BoxFit.fill),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Where a dragged row would land: the rows part around it, or close up when
/// it goes elsewhere. [animate] off snaps it, as when the drop has landed.
class AppDragGap extends StatelessWidget {
  const AppDragGap({
    required this.open,
    required this.height,
    this.indent = 0,
    this.animate = true,
    super.key,
  });

  final bool open;
  final double height;

  /// A row landing inside a folder stands in from its start.
  final double indent;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: open ? 1 : 0),
      duration: animate ? motion.reorder : Duration.zero,
      curve: motion.standard,
      builder: (context, part, slot) => part == 0
          ? const SizedBox.shrink()
          : ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: part,
                child: slot,
              ),
            ),
      child: _Slot(height: height, indent: indent),
    );
  }
}

class _Slot extends StatelessWidget {
  const _Slot({required this.height, required this.indent});

  final double height;
  final double indent;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return SizedBox(
      width: double.infinity,
      height: height,
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          start: spacing.sm + indent,
          end: spacing.sm,
          top: spacing.xs,
          bottom: spacing.xs,
        ),
        child: CustomPaint(
          painter: _WellPainter(
            dark: context.colors.isDark,
            radius: context.radii.md,
          ),
        ),
      ),
    );
  }
}

/// A place pressed into the list: shaded from above, its lower edge lit.
/// Laid over in black and white, so it holds on a card, a wallpaper and glass.
class _WellPainter extends CustomPainter {
  const _WellPainter({required this.dark, required this.radius});

  final bool dark;
  final double radius;

  static const double _blur = 5;
  static const Offset _cast = Offset(0, 3);

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final well = RRect.fromRectAndRadius(bounds, Radius.circular(radius));
    final rim = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.white.withValues(alpha: dark ? 0.08 : 0),
        Colors.white.withValues(alpha: dark ? 0.3 : 0.9),
      ],
    );
    canvas
      ..save()
      ..clipRRect(well)
      ..drawRRect(
        well,
        Paint()..color = Colors.black.withValues(alpha: dark ? 0.45 : 0.06),
      )
      ..drawDRRect(
        well.inflate(_blur * 4),
        well.shift(_cast),
        Paint()
          ..color = Colors.black.withValues(alpha: dark ? 0.8 : 0.22)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, _blur),
      )
      ..restore()
      ..drawRRect(
        well.deflate(0.5),
        Paint()
          ..shader = rim.createShader(bounds)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
  }

  @override
  bool shouldRepaint(_WellPainter oldDelegate) =>
      dark != oldDelegate.dark || radius != oldDelegate.radius;
}

/// How long a drag rests over a closed place before it opens.
const Duration appDragLinger = Duration(milliseconds: 700);

/// Where dragged [T]s can be let go: [accepts] decides for each, and the zone
/// lights up and leans in while one hovers over it. Held there a moment, it
/// calls [onLinger], as a closed category opening to show where they go.
class AppDropZone<T extends Object> extends StatefulWidget {
  const AppDropZone({
    required this.accepts,
    required this.onDrop,
    required this.child,
    this.onLinger,
    this.borderRadius,
    super.key,
  });

  final bool Function(T item) accepts;

  /// The carried items it accepts. The drag holds its places until done.
  final FutureOr<void> Function(List<T> items) onDrop;
  final VoidCallback? onLinger;
  final Widget child;

  /// The child's own corners, [AppRadii.lg] when null.
  final BorderRadius? borderRadius;

  @override
  State<AppDropZone<T>> createState() => _AppDropZoneState<T>();
}

class _AppDropZoneState<T extends Object> extends State<AppDropZone<T>> {
  Timer? _linger;

  @override
  void dispose() {
    _linger?.cancel();
    super.dispose();
  }

  List<T> _taken() =>
      AppDragStage.load.value?.taken<T>(widget.accepts) ?? const [];

  void _left() {
    _linger?.cancel();
    _linger = null;
    AppDragStage.release(AppDragStage.into, this);
  }

  @override
  Widget build(BuildContext context) => DragTarget<T>(
    onWillAcceptWithDetails: (details) =>
        widget.accepts(details.data) || _taken().isNotEmpty,
    onMove: (details) {
      if (_taken().isEmpty) return;
      AppDragStage.claim(AppDragStage.into, this);
      final linger = widget.onLinger;
      if (linger != null) _linger ??= Timer(appDragLinger, linger);
    },
    onLeave: (_) => _left(),
    onAcceptWithDetails: (details) {
      final items = _taken();
      _left();
      if (items.isEmpty) return;
      AppDragStage.land(Future.sync(() => widget.onDrop(items)));
    },
    builder: (context, candidates, rejected) => AppDropHighlight(
      on: candidates.isNotEmpty,
      borderRadius: widget.borderRadius ?? context.radii.lgAll,
      child: widget.child,
    ),
  );
}

/// What takes a dragged row inside, lit while it would: a tinted rim and a
/// small lean towards the row.
class AppDropHighlight extends StatelessWidget {
  const AppDropHighlight({
    required this.on,
    required this.child,
    this.borderRadius,
    super.key,
  });

  final bool on;
  final Widget child;

  /// [AppRadii.md] when null.
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final motion = context.motion;
    return AnimatedScale(
      scale: on ? 1.015 : 1,
      duration: motion.reorder,
      curve: motion.emphasized,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: on ? 1 : 0,
                duration: motion.reorder,
                curve: motion.standard,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.accent.withValues(alpha: 0.12),
                    borderRadius: borderRadius ?? context.radii.mdAll,
                    border: Border.all(color: colors.accentText, width: 2),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row that takes dragged [T]s beside itself: over its upper half before
/// it, over the lower half after it, and the rows part there to show it.
class AppDropSlot<T extends Object> extends StatefulWidget {
  const AppDropSlot({
    required this.accepts,
    required this.onDrop,
    required this.child,
    super.key,
  });

  final bool Function(T item) accepts;

  /// The carried items it accepts. The drag holds its places until done.
  final FutureOr<void> Function(List<T> items, {required bool after}) onDrop;
  final Widget child;

  @override
  State<AppDropSlot<T>> createState() => _AppDropSlotState<T>();
}

class _AppDropSlotState<T extends Object> extends State<AppDropSlot<T>> {
  static final Listenable _stage = Listenable.merge([
    AppDragStage.load,
    AppDragStage.gap,
  ]);

  final GlobalKey _row = GlobalKey();
  bool _after = false;

  List<T> _taken() =>
      AppDragStage.load.value?.taken<T>(widget.accepts) ?? const [];

  /// Measured on the row alone: the part it opens belongs to its own side.
  bool _afterAt(Offset pointer) {
    final box = _row.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return true;
    return box.globalToLocal(pointer).dy > box.size.height / 2;
  }

  void _show({required bool after}) {
    AppDragStage.claim(AppDragStage.gap, this);
    if (after != _after) setState(() => _after = after);
  }

  Offset _pointer(DragTargetDetails<T> details) =>
      details.offset + AppDragStage.anchor;

  @override
  Widget build(BuildContext context) => DragTarget<T>(
    onWillAcceptWithDetails: (details) =>
        widget.accepts(details.data) || _taken().isNotEmpty,
    onMove: (details) {
      if (_taken().isNotEmpty) _show(after: _afterAt(_pointer(details)));
    },
    onLeave: (_) => AppDragStage.release(AppDragStage.gap, this),
    onAcceptWithDetails: (details) {
      final items = _taken();
      if (items.isEmpty) {
        AppDragStage.release(AppDragStage.gap, this);
        return;
      }
      AppDragStage.land(Future.sync(() => widget.onDrop(items, after: _after)));
    },
    builder: (context, candidates, rejected) => ListenableBuilder(
      listenable: _stage,
      builder: (context, row) {
        final load = AppDragStage.load.value;
        final shown = load != null && AppDragStage.gap.value == this;
        Widget gap({required bool after}) => AppDragGap(
          open: shown && _after == after,
          height: load?.height ?? 0,
          animate: load != null && !load.landing,
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [gap(after: false), ?row, gap(after: true)],
        );
      },
      child: KeyedSubtree(key: _row, child: widget.child),
    ),
  );
}
