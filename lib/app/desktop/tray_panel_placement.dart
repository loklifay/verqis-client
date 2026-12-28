import 'dart:ui';

/// Follows the pointer, since the taskbar can sit on any edge, and stays inside
/// the work area.
Rect placeTrayPanel({
  required Offset pointer,
  required Rect workArea,
  required Size panel,
  double margin = 8,
}) {
  final wide = workArea.width - panel.width - margin * 2;
  final tall = workArea.height - panel.height - margin * 2;

  final left = wide <= 0
      ? workArea.left + (workArea.width - panel.width) / 2
      : clampDouble(
          pointer.dx - panel.width / 2,
          workArea.left + margin,
          workArea.right - panel.width - margin,
        );

  final belowPointer = pointer.dy < workArea.center.dy;
  final top = tall <= 0
      ? workArea.top + (workArea.height - panel.height) / 2
      : clampDouble(
          belowPointer ? workArea.top + margin : pointer.dy - panel.height,
          workArea.top + margin,
          workArea.bottom - panel.height - margin,
        );

  return Rect.fromLTWH(left, top, panel.width, panel.height);
}
