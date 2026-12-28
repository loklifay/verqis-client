import 'dart:ui' as ui;

import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'glass_copies.g.dart';

@Riverpod(keepAlive: true)
GlassCopies glassCopies(Ref ref) => GlassCopies();

/// Every blurred backdrop in use by what it was drawn from, so the panes of a
/// window and the routes under each other share one.
class GlassCopies {
  final Map<Object, GlassCopy> _shared = {};

  /// The copy of [key], drawn when nobody holds one. Released by the caller.
  GlassCopy hold(Object key, ui.Image Function() draw) {
    final copy = _shared[key] ??= GlassCopy._(this, key, draw());
    copy._holders++;
    return copy;
  }
}

class GlassCopy {
  GlassCopy._(this._owner, this.key, this.image);

  final GlassCopies _owner;
  final Object key;
  final ui.Image image;
  int _holders = 0;

  void release() {
    _holders--;
    if (_holders > 0) return;
    _owner._shared.remove(key);
    image.dispose();
  }
}
