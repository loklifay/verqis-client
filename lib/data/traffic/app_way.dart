import 'package:meta/meta.dart';

import '../../domain/traffic/traffic_policy.dart';
import 'program_path.dart';

/// Where an app is asked to go, whatever its list means in each profile.
enum AppWay { tunnel, past }

/// Apps sent one way. [companions] is, under each package, the others of its
/// Android uid: the VPN decides for all of them at once.
typedef AppWayEdit = ({
  Set<String> apps,
  AppWay way,
  bool onDesktop,
  Map<String, Set<String>> companions,
});

/// The apps an edit may touch, and those the device decides for whatever a
/// list says: it keeps them off the network, or their group is switched off.
typedef MovableApps = ({
  Set<String> free,
  Set<String> blocked,
  Set<String> groupOff,
});

MovableApps movableApps(
  Iterable<String> apps,
  DevicePolicy device, {
  required bool onDesktop,
}) {
  final blockedKeys = _blockedKeys(device, onDesktop: onDesktop);
  final offKeys = _groupOffKeys(device);
  final free = <String>{};
  final blocked = <String>{};
  final groupOff = <String>{};
  for (final app in apps) {
    final key = programKey(app);
    (blockedKeys.contains(key)
            ? blocked
            : offKeys.contains(key)
            ? groupOff
            : free)
        .add(app);
  }
  return (free: free, blocked: blocked, groupOff: groupOff);
}

/// What an [AppWayEdit] does to one list.
@immutable
final class AppWayChange {
  const AppWayChange._({
    required this.before,
    required this.after,
    required this.added,
    required this.removed,
    required this.held,
    required this.actedBefore,
    required this.actsAfter,
  });

  final SessionApps before;
  final SessionApps after;
  final List<String> added;

  /// With the place each stood at, for [withAppWayUndone].
  final List<({int index, String app})> removed;

  /// Left as they are: a folder or an app of the same uid that stays listed
  /// decides for them.
  final List<String> held;

  /// Whether an app on the list is one the session would act on.
  final bool actedBefore;
  final bool actsAfter;

  bool get changes => added.isNotEmpty || removed.isNotEmpty;

  bool get onlyListed => before.appsMode == AppsMode.onlyListed;

  /// A list that is off, or in the mode that lists nothing, routes nothing.
  bool get inForce => before.appsEnabled && before.appsMode != AppsMode.all;

  bool get empties => actedBefore && !actsAfter;

  /// An «only these» list with nothing on it is not in force, so its last app
  /// leaving sends everything through the tunnel.
  bool get reverses => onlyListed && empties;

  /// The first app on an «only these» list sends everything else past it.
  bool get narrows => onlyListed && inForce && !actedBefore && actsAfter;
}

AppWayChange appWayChange(
  SessionApps apps,
  DevicePolicy device,
  AppWayEdit edit,
) {
  final onDesktop = edit.onDesktop;
  final listed = onDesktop ? apps.appPaths : apps.appPackages;
  final free = movableApps(edit.apps, device, onDesktop: onDesktop).free;
  final idle = {
    ..._blockedKeys(device, onDesktop: onDesktop),
    ..._groupOffKeys(device),
  };
  bool acts(String app) => !idle.contains(programKey(app));

  final adds =
      (edit.way == AppWay.tunnel) == (apps.appsMode == AppsMode.onlyListed);
  final List<String> after;
  var added = const <String>[];
  var removed = const <({int index, String app})>[];
  var held = const <String>[];
  if (adds) {
    final known = {for (final app in listed) programKey(app)};
    added = [
      for (final app in free)
        if (known.add(programKey(app))) app,
    ];
    after = [...listed, ...added];
  } else {
    final wanted = {for (final app in free) programKey(app)};
    final staying = [
      for (final app in listed)
        if (acts(app) && !wanted.contains(programKey(app))) app,
    ];
    final folders = [
      for (final app in staying)
        if (isProgramFolder(app)) programKey(app),
    ];
    bool isHeld(String app) =>
        folders.any(programKey(app).startsWith) ||
        (edit.companions[app]?.any(staying.contains) ?? false);
    held = [
      for (final app in free)
        if (isHeld(app)) app,
    ];
    final leaving = wanted.difference({
      for (final app in held) programKey(app),
    });
    removed = [
      for (final (index, app) in listed.indexed)
        if (leaving.contains(programKey(app))) (index: index, app: app),
    ];
    after = [
      for (final app in listed)
        if (!leaving.contains(programKey(app))) app,
    ];
  }
  return AppWayChange._(
    before: apps,
    after: added.isEmpty && removed.isEmpty
        ? apps
        : _withListed(apps, after, onDesktop: onDesktop),
    added: added,
    removed: removed,
    held: held,
    actedBefore: listed.any(acts),
    actsAfter: after.any(acts),
  );
}

/// The apps of [change] back as they stood, over whatever the list holds now.
/// One the device blocks meanwhile stays off it.
SessionApps withAppWayUndone(
  SessionApps apps,
  DevicePolicy device,
  AppWayChange change, {
  required bool onDesktop,
}) {
  final added = {for (final app in change.added) programKey(app)};
  final restored = [
    for (final app in onDesktop ? apps.appPaths : apps.appPackages)
      if (!added.contains(programKey(app))) app,
  ];
  final kept = {
    ..._blockedKeys(device, onDesktop: onDesktop),
    for (final app in restored) programKey(app),
  };
  for (final (:index, :app) in change.removed) {
    if (kept.contains(programKey(app))) continue;
    restored.insert(index.clamp(0, restored.length), app);
  }
  return _withListed(apps, restored, onDesktop: onDesktop);
}

Set<String> _blockedKeys(DevicePolicy device, {required bool onDesktop}) => {
  for (final app
      in onDesktop ? device.blockedAppPaths : device.blockedAppPackages)
    programKey(app),
};

Set<String> _groupOffKeys(DevicePolicy device) {
  final off = {
    for (final group in device.appGroups)
      if (!group.enabled) group.id,
  };
  return {
    for (final MapEntry(key: app, value: group) in device.appGroupOf.entries)
      if (off.contains(group)) programKey(app),
  };
}

SessionApps _withListed(
  SessionApps apps,
  List<String> listed, {
  required bool onDesktop,
}) => onDesktop
    ? apps.withLists(appPaths: listed)
    : apps.withLists(appPackages: listed);
