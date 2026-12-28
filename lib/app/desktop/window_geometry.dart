import 'dart:ui';

import 'package:shared_preferences/shared_preferences.dart';

import '../../data/settings/preference_writes.dart';

const String windowFrameKey = 'desktop.windowFrame';
const String windowMaximizedKey = 'desktop.windowMaximized';

const Size defaultWindowSize = Size(1100, 720);

/// The smallest that still fits the ring, the state and the server card.
const Size minimumWindowSize = Size(400, 420);

/// Physical pixels, an unparsable value counts as none. Whether it is still on
/// a screen is the runner's call, which knows the current monitors.
final class WindowGeometry {
  const WindowGeometry(this._preferences);

  final SharedPreferencesWithCache _preferences;

  Rect? read() {
    final stored = _preferences.getString(windowFrameKey);
    if (stored == null) return null;
    return switch (stored.split(',').map(int.tryParse).toList()) {
      [final int left, final int top, final int width, final int height]
          when width >= 100 && height >= 100 =>
        Rect.fromLTWH(
          left.toDouble(),
          top.toDouble(),
          width.toDouble(),
          height.toDouble(),
        ),
      _ => null,
    };
  }

  /// Apart from the frame, which keeps the restore bounds.
  bool readMaximized() => _preferences.getBool(windowMaximizedKey) ?? false;

  /// Here and in [write] an unchanged value costs nothing, as each write
  /// replaces the whole settings document.
  Future<void> writeMaximized({required bool maximized}) async {
    if (maximized == readMaximized()) return;
    await _preferences.keepBool(windowMaximizedKey, maximized);
  }

  Future<void> write(Rect frame) async {
    final sides = [
      frame.left,
      frame.top,
      frame.width,
      frame.height,
    ].map((side) => side.round()).join(',');
    if (sides == _preferences.getString(windowFrameKey)) return;
    await _preferences.keepString(windowFrameKey, sides);
  }
}
