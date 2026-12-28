import 'package:flutter/widgets.dart';

/// Rings when the open tab is chosen again at its root, so what shows of it
/// scrolls back to the top.
final class TabReselect extends ChangeNotifier {
  void ring() => notifyListeners();
}

class TabReselectScope extends InheritedWidget {
  const TabReselectScope({
    required this.reselect,
    required super.child,
    super.key,
  });

  final TabReselect reselect;

  /// Not a dependency: the ring is listened to, not rebuilt on.
  static TabReselect? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TabReselectScope>()?.reselect;

  @override
  bool updateShouldNotify(TabReselectScope oldWidget) =>
      reselect != oldWidget.reselect;
}
