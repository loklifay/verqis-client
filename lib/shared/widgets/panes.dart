import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import 'app_empty_state.dart';
import 'app_screen.dart';

/// A list that stands beside the screens under [root] where the window has room.
@immutable
final class PaneList {
  const PaneList({required this.root, required this.list});

  final String root;
  final Widget list;
}

/// Present where a list stands beside the screens it opens: around the list
/// with [list] set, and around the navigator showing those screens.
class PaneScope extends InheritedWidget {
  const PaneScope({
    required this.root,
    required this.list,
    required super.child,
    super.key,
  });

  /// The route whose own screen is the list.
  final String root;
  final bool list;

  static PaneScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaneScope>();

  /// Whether the route below this screen's is [root]: going back there would
  /// show only an empty pane beside the list that already offers it.
  static bool opensFromList(BuildContext context) {
    final scope = maybeOf(context);
    if (scope == null || scope.list) return false;
    final page = ModalRoute.of(context)?.settings;
    final pages =
        Navigator.maybeOf(context)?.widget.pages ?? const <Page<Object?>>[];
    final index = pages.indexWhere((candidate) => identical(candidate, page));
    return index > 0 && pages[index - 1].name == scope.root;
  }

  @override
  bool updateShouldNotify(PaneScope oldWidget) =>
      root != oldWidget.root || list != oldWidget.list;
}

extension PaneNavigation on BuildContext {
  /// From the list beside the screens, replaces the open screen instead of
  /// stacking another behind it.
  void openFromList(String location) {
    if (PaneScope.maybeOf(this)?.list ?? false) {
      go(location);
      return;
    }
    unawaited(push<void>(location));
  }
}

/// What a list's own route shows beside the list.
class PanePlaceholder extends StatelessWidget {
  const PanePlaceholder({required this.icon, required this.title, super.key});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) => AppScreen(
    title: null,
    showBack: false,
    scrollable: false,
    child: Center(
      child: AppEmptyState(icon: icon, title: title),
    ),
  );
}
