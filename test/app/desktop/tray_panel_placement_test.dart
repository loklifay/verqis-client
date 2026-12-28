import 'dart:ui';

import 'package:verqis_client/app/desktop/tray_panel_placement.dart';
import 'package:flutter_test/flutter_test.dart';

/// A 1920×1080 screen with the taskbar at the bottom.
const Rect _workArea = Rect.fromLTWH(0, 0, 1920, 1040);

const Size _panel = Size(304, 248);

void main() {
  test('a click on a bottom tray puts the panel above the pointer', () {
    final bounds = placeTrayPanel(
      pointer: const Offset(1700, 1035),
      workArea: _workArea,
      panel: _panel,
    );

    expect(bounds.bottom, _workArea.bottom - 8);
    expect(bounds.center.dx, closeTo(1700, 1));
  });

  test('a click on a top tray puts the panel below it', () {
    final bounds = placeTrayPanel(
      pointer: const Offset(960, 6),
      workArea: _workArea,
      panel: _panel,
    );

    expect(bounds.top, greaterThanOrEqualTo(_workArea.top));
    expect(bounds.top, lessThan(_panel.height));
  });

  test('the panel never leaves the work area', () {
    for (final pointer in <Offset>[
      Offset.zero,
      const Offset(1919, 1039),
      const Offset(4, 1039),
      const Offset(1919, 4),
    ]) {
      final bounds = placeTrayPanel(
        pointer: pointer,
        workArea: _workArea,
        panel: _panel,
      );

      expect(_workArea.contains(bounds.topLeft), isTrue, reason: '$pointer');
      expect(
        _workArea.contains(bounds.bottomRight - const Offset(1, 1)),
        isTrue,
        reason: '$pointer',
      );
    }
  });

  test('the panel follows the pointer onto another monitor', () {
    const second = Rect.fromLTWH(1920, 0, 1280, 984);

    final bounds = placeTrayPanel(
      pointer: const Offset(3100, 980),
      workArea: second,
      panel: _panel,
    );

    expect(bounds.left, greaterThanOrEqualTo(second.left));
    expect(bounds.right, lessThanOrEqualTo(second.right));
  });

  test(
    'a work area smaller than the panel centres it instead of hiding it',
    () {
      const tiny = Rect.fromLTWH(0, 0, 200, 200);

      final bounds = placeTrayPanel(
        pointer: const Offset(10, 190),
        workArea: tiny,
        panel: _panel,
      );

      expect(bounds.center, tiny.center);
    },
  );
}
