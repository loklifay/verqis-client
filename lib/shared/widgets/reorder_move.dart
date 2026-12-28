import 'package:flutter/foundation.dart';

/// Where the item a reorderable carries stands, and the order a drop left on
/// screen until the ids follow it. The owner rebuilds after every change.
class ReorderMove {
  int? _from;
  int? _to;

  /// The new order may come a frame after the drop, and the old one must not
  /// flash between.
  List<Object>? _held;
  List<Object>? _heldOver;

  bool get carrying => _from != null;

  /// Whether the places travel, carried or settling.
  bool get moving => carrying || _held != null;

  int? get to => _to;

  /// The order to draw of [ids], which lets a held one go once they moved.
  List<Object> shown(List<Object> ids) {
    if (_heldOver case final over? when !listEquals(over, ids)) _release();
    return switch ((_from, _to)) {
      (final int from, final int to) => _moved(ids, from, to),
      _ => _held ?? ids,
    };
  }

  void lift(int index) {
    _from = index;
    _to = index;
    _release();
  }

  void over(int place) => _to = place;

  /// Outside the target the item would fall back where it was.
  void leave() => _to = _from;

  void land() {
    _from = null;
    _to = null;
  }

  /// Ends the carrying with the new place of [from], null where it stays.
  int? drop(List<Object> ids, int from) {
    final to = _to ?? from;
    land();
    if (to == from) return null;
    hold(ids, from, to);
    return to;
  }

  /// Shows [ids] with [from] at [to] until they change.
  void hold(List<Object> ids, int from, int to) {
    _held = _moved(ids, from, to);
    _heldOver = ids;
  }

  void _release() {
    _held = null;
    _heldOver = null;
  }

  static List<Object> _moved(List<Object> ids, int from, int to) => [...ids]
    ..removeAt(from)
    ..insert(to, ids[from]);
}
