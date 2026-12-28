import 'package:meta/meta.dart';

import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_policy_edits.dart';
import 'profile_policy.dart';

/// Lists by the profile they are of, null for the standard settings, and
/// whether the apps kept off the network are among them.
typedef AppListsNamed = ({Set<String?> lists, bool blocked});

/// The lists of their own that hold any of [apps]. [profiles] may name a
/// profile twice, as stored and as its draft.
AppListsNamed listsHolding(
  Set<String> apps, {
  required TrafficPolicy policy,
  required Iterable<SettingsProfile> profiles,
  required bool onDesktop,
}) {
  bool holds(SessionApps listed) =>
      (onDesktop ? listed.appPaths : listed.appPackages).any(apps.contains);
  return (
    lists: {
      if (holds(policy.session.apps)) null,
      for (final profile in profiles)
        if (profile.apps case final listed? when holds(listed)) profile.id,
    },
    blocked: (onDesktop ? policy.blockedAppPaths : policy.blockedAppPackages)
        .any(apps.contains),
  );
}

/// The lists of this device that hold apps of one group. A group is the
/// device's, so an edit of it acts in all of them, whichever is on the screen.
@immutable
final class AppGroupReach {
  const AppGroupReach._({required this.holding, required this.emptied});

  final AppListsNamed holding;

  /// Of those lists, the «only these» ones that act now and would not without the
  /// apps of the group.
  final Set<String?> emptied;

  int get count => holding.lists.length + (holding.blocked ? 1 : 0);
}

/// [profiles] may name a profile twice, as stored and as its draft.
AppGroupReach appGroupReach(
  String groupId, {
  required TrafficPolicy policy,
  required Iterable<SettingsProfile> profiles,
  required bool onDesktop,
}) {
  final members = policy.appsOfGroup(groupId);
  final left = policy.withoutAppGroup(groupId, withApps: true);
  final emptied = <String?>{};
  void look(String? id, TrafficPolicy now, TrafficPolicy Function() after) {
    if (now.appsOnlyListed(onDesktop: onDesktop) &&
        !after().appsOnlyListed(onDesktop: onDesktop)) {
      emptied.add(id);
    }
  }

  look(null, policy, () => left);
  for (final profile in profiles) {
    final apps = profile.apps;
    if (apps == null) continue;
    look(
      profile.id,
      profileView(policy, profile),
      () => profileView(left, profile.copyWith(apps: apps.without(members))),
    );
  }
  return AppGroupReach._(
    holding: listsHolding(
      members,
      policy: policy,
      profiles: profiles,
      onDesktop: onDesktop,
    ),
    emptied: emptied,
  );
}
