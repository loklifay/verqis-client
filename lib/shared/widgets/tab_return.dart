import 'package:flutter/widgets.dart';

import '../../app/navigation_tabs.dart';

/// A jump into another tab's screen: the jump switches tabs and leaves no page
/// of the origin beneath it, so the screen it opened leads back by this.
@immutable
final class TabReturn {
  const TabReturn({required this.location, required this.origin});

  /// The matched location of the screen the jump opened.
  final String location;
  final AppTab origin;
}

/// A router that records its jumps between tabs.
abstract interface class TabReturns {
  ValueNotifier<TabReturn?> get tabReturn;
}

class TabReturnScope extends InheritedNotifier<ValueNotifier<TabReturn?>> {
  const TabReturnScope({
    required ValueNotifier<TabReturn?> super.notifier,
    required this.onReturn,
    required super.child,
    super.key,
  });

  final VoidCallback onReturn;

  /// The way back for the screen at [location], null when it was not jumped to.
  static VoidCallback? of(BuildContext context, String? location) {
    final scope = context.dependOnInheritedWidgetOfExactType<TabReturnScope>();
    if (scope == null || location == null) return null;
    return scope.notifier?.value?.location == location ? scope.onReturn : null;
  }
}
