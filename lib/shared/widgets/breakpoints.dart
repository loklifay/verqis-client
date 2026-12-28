import 'package:flutter/widgets.dart';

import 'adaptive_scaffold.dart';

/// Layout follows the window width, not the device kind.
abstract final class _AppBreakpoints {
  static const double desktop = 900;

  /// What a list and the screen it opens need side by side, past the panel:
  /// 1600 with the full panel, less once it is folded to the rail.
  static const double panes = 1360;

  /// Below this a column ending in a server card does not fit: the ring alone is
  /// 208 px.
  static const double shortWindow = 560;
}

enum AppLayout {
  /// One column, navigation below.
  compact,

  /// A sideways phone: too short for the upright composition.
  landscape,

  wide,

  /// [wide], with room for a list beside the screen it opens.
  expanded;

  bool get hasSidebar => this == wide || this == expanded;

  /// The panes are decided by the room the panel leaves, not by the window.
  static AppLayout of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (size.width >= _AppBreakpoints.desktop) {
      final panel = SidebarFold.of(context)
          ? AdaptiveScaffold.railWidth
          : AdaptiveScaffold.sidebarWidth;
      return size.width - panel >= _AppBreakpoints.panes
          ? AppLayout.expanded
          : AppLayout.wide;
    }
    if (size.height < _AppBreakpoints.shortWindow && size.width > size.height) {
      return AppLayout.landscape;
    }
    return AppLayout.compact;
  }
}

/// Whether the sidebar is folded to the rail. Sits above the router, so every
/// screen and redirect lays out against the same panel.
class SidebarFold extends InheritedWidget {
  const SidebarFold({required this.folded, required super.child, super.key});

  final bool folded;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SidebarFold>()?.folded ??
      false;

  @override
  bool updateShouldNotify(SidebarFold oldWidget) => folded != oldWidget.folded;
}
