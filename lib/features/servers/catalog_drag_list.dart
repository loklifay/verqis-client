import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../shared/widgets/app_drag.dart';

@immutable
final class DragListRow {
  const DragListRow({
    required this.id,
    required this.build,
    this.isServer = true,
    this.takesServers = false,
    this.parent,
  });

  /// Unique across the list, servers and groups together.
  final String id;

  /// The row with [grip] at its start.
  final Widget Function(Widget? grip) build;

  /// Only a server goes into a group.
  final bool isServer;

  /// A group: a server let go over its middle goes inside.
  final bool takesServers;

  /// The open folder the row stands in, null at the top level.
  final String? parent;
}

/// Where a row was let go on another: above it, under it, or inside a group.
enum DropZone { before, after, into }

typedef _Hover = ({String rowId, DropZone zone});

/// A drag from the lift to the landing: the lifted row first, then those it
/// carries. The list shows one gap, where they would land, and at the start
/// that is the place the lifted one left.
typedef _Session = ({
  List<DragListRow> rows,
  double height,
  _Hover? hover,
  bool captured,
  bool landing,
});

typedef _Landed = ({Set<String> ids, int tick});

/// The server list's own reordering: unlike `ReorderableListView` a row can
/// also be let go *onto* a group. Every row carries its grip, so there is no
/// reorder mode.
class CatalogDragList extends StatefulWidget {
  const CatalogDragList({
    required this.rows,
    required this.footer,
    required this.controller,
    required this.onDrop,
    this.carries,
    this.onLinger,
    this.header,
    this.intoGroups = true,
    this.padding = EdgeInsets.zero,
    this.itemWrapper,
    super.key,
  });

  final List<DragListRow> rows;
  final Widget footer;
  final Widget? header;
  final ScrollController controller;

  /// [target] is the row let go on. [dragged] holds the lifted row first.
  final void Function(
    List<DragListRow> dragged,
    DragListRow target,
    DropZone zone,
  )
  onDrop;

  /// The ids of the rows that go with [lifted], as the selection does.
  final List<String> Function(DragListRow lifted)? carries;

  /// A closed group the drag rests over a moment, to be opened.
  final ValueChanged<DragListRow>? onLinger;

  /// Whether a server may be let go into a closed group.
  final bool intoGroups;

  final EdgeInsets padding;

  /// Around every row, as the dividers are.
  final Widget Function(int index, Widget row)? itemWrapper;

  @override
  State<CatalogDragList> createState() => _CatalogDragListState();
}

class _CatalogDragListState extends State<CatalogDragList> {
  final GlobalKey _viewport = GlobalKey();
  final ValueNotifier<_Session?> _session = ValueNotifier(null);
  final ValueNotifier<_Landed?> _landed = ValueNotifier(null);
  final ValueNotifier<ui.Image?> _image = ValueNotifier(null);
  final Map<String, _TargetState> _targets = {};
  Timer? _edgeScroll;
  Timer? _settle;
  Timer? _linger;
  Offset? _pointer;
  Size _liftedSize = Size.zero;
  Set<String> _landing = const {};
  int _drops = 0;
  ({int pointer, Offset at, Duration time})? _tap;

  static const double _edge = 56;
  static const double _step = 14;

  /// How long a landed row waits for the catalog before it shows where it
  /// was: a drop that changes nothing never reorders the rows.
  static const Duration _settleLimit = Duration(seconds: 1);

  ScrollController get _scroll => widget.controller;

  @override
  void didUpdateWidget(CatalogDragList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!(_session.value?.landing ?? false)) return;
    final before = [for (final row in oldWidget.rows) row.id];
    final after = [for (final row in widget.rows) row.id];
    if (!listEquals(before, after)) _clear(glow: _landing);
  }

  @override
  void dispose() {
    _edgeScroll?.cancel();
    _settle?.cancel();
    _linger?.cancel();
    _forgetImage();
    _session.dispose();
    _landed.dispose();
    _image.dispose();
    super.dispose();
  }

  void _forgetImage() {
    _image.value?.dispose();
    _image.value = null;
  }

  DragListRow? _rowWithId(String id) {
    for (final row in widget.rows) {
      if (row.id == id) return row;
    }
    return null;
  }

  double _heightOf(String id, double otherwise) {
    final height = _targets[id]?._height ?? 0;
    return height > 0 ? height : otherwise;
  }

  void _started(_TargetState lifted, Offset anchor) {
    _clear();
    _landed.value = null;
    final row = lifted.widget.row;
    _liftedSize = lifted._size;
    final height = _liftedSize.height;
    final others = [
      for (final id in widget.carries?.call(row) ?? const <String>[])
        if (id != row.id) ?_rowWithId(id),
    ];
    final rows = [row, ...others];
    final total =
        height +
        others.fold(0.0, (sum, other) => sum + _heightOf(other.id, height));
    _session.value = (
      rows: rows,
      height: total,
      hover: (rowId: row.id, zone: DropZone.before),
      captured: false,
      landing: false,
    );
    AppDragStage.begin([for (final row in rows) row.id], total, anchor: anchor);
    appSnapshotSoon(lifted, lifted._body, (image) {
      final session = _session.value;
      if (session == null || session.rows.first.id != row.id) {
        image?.dispose();
        return;
      }
      _forgetImage();
      _image.value = image;
      _session.value = (
        rows: session.rows,
        height: session.height,
        hover: session.hover,
        captured: true,
        landing: session.landing,
      );
    });
  }

  void _ended() {
    _edgeScroll?.cancel();
    _edgeScroll = null;
    _linger?.cancel();
    _linger = null;
    _pointer = null;
    _forgetImage();
    if (!(_session.value?.landing ?? false)) _clear();
  }

  void _clear({Set<String> glow = const {}}) {
    _settle?.cancel();
    _settle = null;
    _landing = const {};
    _session.value = null;
    AppDragStage.end();
    if (glow.isNotEmpty) _landed.value = (ids: glow, tick: ++_drops);
  }

  /// The drop does what the gap showed, wherever over the list it is let go.
  void _dropped() {
    final session = _session.value;
    final hover = session?.hover;
    AppDragStage.into.value = null;
    if (session == null || hover == null) {
      _clear();
      return;
    }
    final lifted = session.rows.first;
    final stays = hover.rowId == lifted.id && session.rows.length == 1;
    final target = stays ? null : _rowWithId(hover.rowId);
    if (target == null) {
      _clear();
      return;
    }
    _landing = hover.zone == DropZone.into
        ? {target.id}
        : {for (final row in session.rows) row.id};
    _session.value = (
      rows: session.rows,
      height: session.height,
      hover: hover,
      captured: session.captured,
      landing: true,
    );
    _settle = Timer(_settleLimit, _clear);
    widget.onDrop(session.rows, target, hover.zone);
  }

  /// Scrolls while the pointer rests near an edge, not only while it moves.
  void _dragMoved(Offset global) {
    _pointer = global;
    AppDragStage.pointer.value = global;
    _track();
    _edgeScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      final pointer = _pointer;
      final box = _viewport.currentContext?.findRenderObject();
      if (pointer == null || box is! RenderBox || !_scroll.hasClients) return;
      final local = box.globalToLocal(pointer);
      final double delta;
      if (local.dy < _edge) {
        delta = -_step;
      } else if (local.dy > box.size.height - _edge) {
        delta = _step;
      } else {
        return;
      }
      final position = _scroll.position;
      _scroll.jumpTo(
        (position.pixels + delta).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      _track();
    });
  }

  void _track() {
    final session = _session.value;
    final pointer = _pointer;
    if (session == null || session.landing || pointer == null) return;
    final hover = _hoverAt(pointer, session);
    if (hover == session.hover) return;
    _session.value = (
      rows: session.rows,
      height: session.height,
      hover: hover,
      captured: session.captured,
      landing: false,
    );
    final into = hover?.zone == DropZone.into ? hover?.rowId : null;
    if (into != null && into != AppDragStage.into.value) {
      unawaited(HapticFeedback.selectionClick());
    }
    AppDragStage.into.value = into;
    _lingerOver(into);
  }

  /// A closed group held under the drag opens.
  void _lingerOver(String? into) {
    _linger?.cancel();
    _linger = null;
    final linger = widget.onLinger;
    final group = into == null ? null : _rowWithId(into);
    if (linger == null || group == null) return;
    if (widget.rows.any((row) => row.parent == group.id)) return;
    _linger = Timer(appDragLinger, () => linger(group));
  }

  /// Off the list the rows go back to their place. Over a divider or the
  /// header they stay where they were aimed.
  _Hover? _hoverAt(Offset global, _Session session) {
    final viewport = _viewport.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return session.hover;
    final inside = Offset.zero & viewport.size;
    if (!inside.contains(viewport.globalToLocal(global))) return null;
    final dragged = session.rows.first;
    for (final target in _targets.values) {
      final fraction = target.fractionAt(global);
      if (fraction == null) continue;
      final row = target.widget.row;
      if (session.rows.any((carried) => carried.id == row.id)) {
        return (rowId: dragged.id, zone: DropZone.before);
      }
      return _aimed(row, dragged, _zoneOf(row, dragged, fraction));
    }
    return session.hover;
  }

  DropZone _zoneOf(DragListRow target, DragListRow dragged, double fraction) {
    if (target.takesServers && dragged.isServer && widget.intoGroups) {
      if (fraction < 0.25) return DropZone.before;
      if (fraction > 0.75) return DropZone.after;
      return DropZone.into;
    }
    return fraction < 0.5 ? DropZone.before : DropZone.after;
  }

  /// A group lands at the top level, so over an open folder's servers the gap
  /// opens where it will go: after the folder's last one.
  _Hover _aimed(DragListRow target, DragListRow dragged, DropZone zone) {
    final folder = dragged.isServer
        ? null
        : target.parent ?? (zone == DropZone.after ? target.id : null);
    final last = folder == null
        ? null
        : widget.rows.where((row) => row.parent == folder).lastOrNull;
    return last == null
        ? (rowId: target.id, zone: zone)
        : (rowId: last.id, zone: DropZone.after);
  }

  /// Whether a server let go beside [target] would stand inside a folder.
  bool _landsInside(DragListRow target, DragListRow dragged, DropZone? zone) {
    if (!dragged.isServer || zone == null || zone == DropZone.into) {
      return false;
    }
    if (target.parent != null) return true;
    return zone == DropZone.after &&
        target.takesServers &&
        widget.rows.any((row) => row.parent == target.id);
  }

  void _pointerDown(PointerDownEvent event) {
    if (_session.value == null) return;
    _tap = (pointer: event.pointer, at: event.position, time: event.timeStamp);
  }

  /// A tap of the other hand on a server while one is carried gathers it.
  void _pointerUp(PointerUpEvent event) {
    final tap = _tap;
    if (tap == null || tap.pointer != event.pointer) return;
    _tap = null;
    if ((event.position - tap.at).distance > kTouchSlop) return;
    if (event.timeStamp - tap.time > kLongPressTimeout) return;
    final session = _session.value;
    if (session == null || session.landing || !session.rows.first.isServer) {
      return;
    }
    for (final target in _targets.values) {
      if (target.fractionAt(event.position) == null) continue;
      final row = target.widget.row;
      if (!row.isServer ||
          session.rows.any((carried) => carried.id == row.id)) {
        return;
      }
      if (target._bodyRect case final from?) {
        if (appSnapshot(context, target._body) case final image?) {
          AppDragStage.fly(context, image, from);
        }
      }
      final height = _heightOf(row.id, _liftedSize.height);
      _session.value = (
        rows: [...session.rows, row],
        height: session.height + height,
        hover: session.hover,
        captured: session.captured,
        landing: false,
      );
      AppDragStage.carry(row.id, height);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final header = widget.header;
    final offset = header == null ? 0 : 1;
    final list = ListView.builder(
      key: _viewport,
      controller: _scroll,
      padding: widget.padding,
      itemCount: rows.length + 1 + offset,
      itemBuilder: (context, index) {
        if (header != null && index == 0) return header;
        final at = index - offset;
        if (at == rows.length) return widget.footer;
        final row = rows[at];
        final target = KeyedSubtree(
          key: ValueKey(row.id),
          child: _Target(row: row, list: this),
        );
        return widget.itemWrapper?.call(at, target) ?? target;
      },
    );
    return DragTarget<DragListRow>(
      onAcceptWithDetails: (_) => _dropped(),
      builder: (context, candidates, rejected) => Listener(
        onPointerDown: _pointerDown,
        onPointerUp: _pointerUp,
        child: ValueListenableBuilder<_Session?>(
          valueListenable: _session,
          builder: (context, session, list) => AbsorbPointer(
            absorbing: session != null && !session.landing,
            child: list,
          ),
          child: list,
        ),
      ),
    );
  }
}

typedef _View = ({
  bool lifted,
  bool folded,
  bool hole,
  bool holeAnimates,
  DropZone? zone,
  bool inside,
  double height,
  bool animate,
  int? glow,
});

const _View _resting = (
  lifted: false,
  folded: false,
  hole: false,
  holeAnimates: false,
  zone: null,
  inside: false,
  height: 0,
  animate: false,
  glow: null,
);

class _Target extends StatefulWidget {
  const _Target({required this.row, required this.list});

  final DragListRow row;
  final _CatalogDragListState list;

  @override
  State<_Target> createState() => _TargetState();
}

/// Listens to the drag itself, so a moving gap rebuilds the rows it touches
/// and not the list.
class _TargetState extends State<_Target>
    with AutomaticKeepAliveClientMixin<_Target> {
  final GlobalKey _body = GlobalKey();
  _View _view = _resting;

  _CatalogDragListState get _list => widget.list;

  /// The lifted row's grip carries the drag: scrolled away, it must stay.
  @override
  bool get wantKeepAlive => _view.lifted;

  @override
  void initState() {
    super.initState();
    _list._targets[widget.row.id] = this;
    _list._session.addListener(_changed);
    _list._landed.addListener(_changed);
    _view = _viewOf();
  }

  @override
  void didUpdateWidget(_Target oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.row.id != widget.row.id) {
      _forget(oldWidget.row.id);
      _list._targets[widget.row.id] = this;
    }
    _view = _viewOf();
  }

  @override
  void dispose() {
    _forget(widget.row.id);
    _list._session.removeListener(_changed);
    _list._landed.removeListener(_changed);
    super.dispose();
  }

  void _forget(String id) {
    if (identical(_list._targets[id], this)) _list._targets.remove(id);
  }

  void _changed() {
    final next = _viewOf();
    if (next == _view) return;
    final kept = next.lifted != _view.lifted;
    setState(() => _view = next);
    if (kept) updateKeepAlive();
  }

  _View _viewOf() {
    final id = widget.row.id;
    final landed = _list._landed.value;
    final glow = landed != null && landed.ids.contains(id) ? landed.tick : null;
    final session = _list._session.value;
    if (session == null) {
      return (
        lifted: false,
        folded: false,
        hole: false,
        holeAnimates: false,
        zone: null,
        inside: false,
        height: 0,
        animate: false,
        glow: glow,
      );
    }
    final hover = session.hover;
    final dragged = session.rows.first;
    final lifted = dragged.id == id && session.captured;
    final carried = session.rows.any((row) => row.id == id);
    final zone = !carried && hover?.rowId == id ? hover?.zone : null;
    return (
      lifted: lifted,
      folded: carried && dragged.id != id,
      hole: lifted && (hover == null || hover.rowId == id),
      holeAnimates: lifted && _view.lifted,
      zone: zone,
      inside: lifted
          ? dragged.parent != null
          : _list._landsInside(widget.row, dragged, zone),
      height: session.height,
      animate: true,
      glow: glow,
    );
  }

  /// How far down the row [global] is, 0 at its top and 1 at its bottom, or
  /// null off this item. The gaps the row opens count beyond those bounds.
  double? fractionAt(Offset global) {
    final item = context.findRenderObject();
    if (item is! RenderBox || !item.attached || !item.hasSize) return null;
    if (!(Offset.zero & item.size).contains(item.globalToLocal(global))) {
      return null;
    }
    if (_view.lifted) return 0;
    final body = _body.currentContext?.findRenderObject();
    if (body is! RenderBox || !body.hasSize || body.size.height == 0) {
      return null;
    }
    return body.globalToLocal(global).dy / body.size.height;
  }

  Size get _size {
    final body = _body.currentContext?.findRenderObject();
    return body is RenderBox && body.hasSize ? body.size : Size.zero;
  }

  double get _height => _size.height;

  Rect? get _bodyRect {
    final body = _body.currentContext?.findRenderObject();
    if (body is! RenderBox || !body.hasSize) return null;
    return body.localToGlobal(Offset.zero) & body.size;
  }

  /// The lifted copy rises from where the row stands, not under the pointer.
  Offset _anchor(Offset global) {
    final body = _body.currentContext?.findRenderObject();
    return body is RenderBox ? body.globalToLocal(global) : Offset.zero;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final view = _view;
    final indent = view.inside ? context.spacing.lg : 0.0;
    Widget gap({required bool open, bool animate = true}) => AppDragGap(
      open: open,
      height: view.height,
      indent: indent,
      animate: view.animate && animate,
    );
    final row = widget.row;
    final glow = view.glow;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        gap(open: view.zone == DropZone.before),
        AppFold(
          folded: view.folded,
          animate: view.animate,
          child: Offstage(
            offstage: view.lifted,
            child: AppDropHighlight(
              on: view.zone == DropZone.into,
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  RepaintBoundary(
                    key: _body,
                    child: LayoutBuilder(
                      builder: (context, constraints) => row.build(
                        _Grip(
                          row: row,
                          image: _list._image,
                          size: () => _list._liftedSize,
                          onStarted: (anchor) => _list._started(this, anchor),
                          anchor: _anchor,
                          onMoved: _list._dragMoved,
                          onEnded: _list._ended,
                        ),
                      ),
                    ),
                  ),
                  if (glow != null)
                    Positioned.fill(
                      child: IgnorePointer(child: _Glow(key: ValueKey(glow))),
                    ),
                ],
              ),
            ),
          ),
        ),
        gap(open: view.hole, animate: view.holeAnimates),
        gap(open: view.zone == DropZone.after),
      ],
    );
  }
}

/// The handle carries the drag: a long press on the row opens its menu.
class _Grip extends StatefulWidget {
  const _Grip({
    required this.row,
    required this.image,
    required this.size,
    required this.onStarted,
    required this.anchor,
    required this.onMoved,
    required this.onEnded,
  });

  final DragListRow row;
  final ValueListenable<ui.Image?> image;
  final Size Function() size;
  final ValueChanged<Offset> onStarted;
  final Offset Function(Offset global) anchor;
  final ValueChanged<Offset> onMoved;
  final VoidCallback onEnded;

  @override
  State<_Grip> createState() => _GripState();
}

class _GripState extends State<_Grip> {
  Offset _anchor = Offset.zero;

  @override
  Widget build(BuildContext context) => AppGripDraggable<DragListRow>(
    data: widget.row,
    dragAnchorStrategy: (draggable, context, position) =>
        _anchor = widget.anchor(position),
    onDragStarted: () => widget.onStarted(_anchor),
    onDragUpdate: (details) => widget.onMoved(details.globalPosition),
    onDragEnd: (_) => widget.onEnded(),
    feedback: AppLiftedSnapshot(image: widget.image, size: widget.size),
    child: const MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: AppGripIcon(),
    ),
  );
}

class _Glow extends StatelessWidget {
  const _Glow({super.key});

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final accent = context.colors.accent;
    final radius = context.radii.mdAll;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1, end: 0),
      duration: motion.reveal,
      curve: motion.decelerate,
      builder: (context, light, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.2 * light),
          borderRadius: radius,
        ),
      ),
    );
  }
}
