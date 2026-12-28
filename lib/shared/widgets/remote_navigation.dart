import 'package:flutter/widgets.dart';

/// Set over the whole app on a television, where the remote's arrows are the
/// only way around. Not `NavigationMode.directional`, which also makes every
/// disabled control and every row without an action a stop for the arrows.
class RemoteNavigation extends InheritedWidget {
  const RemoteNavigation({
    required this.enabled,
    required super.child,
    super.key,
  });

  final bool enabled;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RemoteNavigation>()?.enabled ??
      false;

  @override
  bool updateShouldNotify(RemoteNavigation oldWidget) =>
      enabled != oldWidget.enabled;
}
