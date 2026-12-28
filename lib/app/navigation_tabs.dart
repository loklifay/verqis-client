/// Plain Dart: the router, the panel and the setting all read it.
library;

import 'package:meta/meta.dart';

import 'routes.dart';

/// A destination of the navigation panel, each with a stack of its own.
enum AppTab {
  home(AppRoutes.home),
  servers(AppRoutes.servers),
  share(AppRoutes.share),
  splitTunneling(AppRoutes.splitTunneling),
  diagnostics(AppRoutes.diagnostics),
  settings(AppRoutes.settings);

  const AppTab(this.root);

  final String root;

  bool get optional => this != home && this != settings;

  /// Five fit the phone's bar with the screen's own button beside it, each at
  /// a finger-sized target.
  static const int optionalLimit = 3;

  /// Whose stack holds this one's screens while it is off the panel: where
  /// they were before they could be a tab.
  AppTab get host => switch (this) {
    servers => home,
    share || splitTunneling || diagnostics => settings,
    home || settings => this,
  };

  /// Protocol screens open from a server's.
  List<String> get roots => switch (this) {
    servers => const [AppRoutes.servers, AppRoutes.protocols],
    _ => [root],
  };
}

/// The optional places between home and settings. A place may stand empty:
/// the panel closes it up, the setting keeps where it is.
@immutable
final class PanelPlaces {
  PanelPlaces(Iterable<AppTab?> places)
    : places = List.unmodifiable(places),
      assert(places.length == AppTab.optionalLimit),
      assert(places.every((tab) => tab == null || tab.optional)),
      assert(
        places.nonNulls.toSet().length == places.nonNulls.length,
        'a tab stands in one place',
      );

  factory PanelPlaces.of(Iterable<AppTab> tabs) => PanelPlaces([
    for (var index = 0; index < AppTab.optionalLimit; index++)
      tabs.elementAtOrNull(index),
  ]);

  /// Unknown, fixed and repeated names leave their place empty.
  factory PanelPlaces.decode(List<String> names) {
    final seen = <AppTab>{};
    return PanelPlaces([
      for (var index = 0; index < AppTab.optionalLimit; index++)
        switch (AppTab.values.asNameMap()[names.elementAtOrNull(index)]) {
          final AppTab tab when tab.optional && seen.add(tab) => tab,
          _ => null,
        },
    ]);
  }

  static final PanelPlaces fallback = PanelPlaces.of(const [AppTab.share]);

  final List<AppTab?> places;

  List<String> encode() => [for (final tab in places) tab?.name ?? ''];

  /// In panel order: home first, settings last.
  List<AppTab> get tabs => [AppTab.home, ...places.nonNulls, AppTab.settings];

  Iterable<AppTab> get free =>
      AppTab.values.where((tab) => tab.optional && !places.contains(tab));

  PanelPlaces put(int place, AppTab? tab) => PanelPlaces([
    for (final (index, standing) in places.indexed)
      index == place ? tab : (standing == tab ? null : standing),
  ]);

  /// The others shift towards the place [from] left, empty places too.
  PanelPlaces move(int from, int to) => PanelPlaces(
    [...places]
      ..removeAt(from)
      ..insert(to, places[from]),
  );

  /// [from] and [to] count the tabs that stand, as the panel shows them.
  /// The empty places stay where they are.
  PanelPlaces reorder(int from, int to) {
    final standing = [...places.nonNulls];
    standing.insert(to, standing.removeAt(from));
    final next = standing.iterator;
    return PanelPlaces([
      for (final tab in places) tab == null ? null : (next..moveNext()).current,
    ]);
  }

  @override
  bool operator ==(Object other) =>
      other is PanelPlaces &&
      Iterable<int>.generate(AppTab.optionalLimit)
          .every((index) => other.places[index] == places[index]);

  @override
  int get hashCode => Object.hashAll(places);
}

/// The tab on [tabs] whose stack holds [path], null for the flows that open
/// over every tab.
AppTab? tabOf(String path, List<AppTab> tabs) {
  AppTab? owner;
  var longest = -1;
  for (final tab in AppTab.values) {
    for (final root in tab.roots) {
      final holds = root == AppRoutes.home
          ? path == root
          : path == root || path.startsWith('$root/');
      if (holds && root.length > longest) {
        owner = tab;
        longest = root.length;
      }
    }
  }
  if (owner == null) return null;
  return tabs.contains(owner) ? owner : owner.host;
}
