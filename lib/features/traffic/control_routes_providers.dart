import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/traffic/control_routes.dart';
import '../../domain/traffic/held_update.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../settings/settings_profiles_providers.dart';
import 'list_checks_providers.dart';
import 'rule_list_providers.dart';
import 'traffic_providers.dart';

part 'control_routes_providers.g.dart';

typedef ControlReviewer = Future<ControlReview> Function(
  List<ControlledRules> policies, {
  List<TrafficRule> current,
  List<TrafficRule> arriving,
});

/// Runs on another isolate, which a widget test cannot wait for.
@Riverpod(keepAlive: true)
ControlReviewer controlReviewer(Ref ref) {
  final read = ref.watch(ruleListReaderProvider);
  return (policies, {current = const [], arriving = const []}) =>
      reviewListUpdate(policies, read, current: current, arriving: arriving);
}

/// The policies a fetched list is checked under, each a column of the control
/// names. A profile without rules of its own follows the standard one.
@riverpod
List<ControlledPolicy> controlledPoliciesNow(Ref ref) {
  final standard = ref.watch(trafficPolicyControllerProvider).value;
  if (standard == null) return const [];
  return controlledPolicies(
    standard,
    ref.watch(profilesEnabledControllerProvider)
        ? ref.watch(settingsProfilesControllerProvider).value
        : null,
  );
}

/// Where the control names go by the rules in force.
@riverpod
Future<List<ControlCheck>> controlRoutesNow(Ref ref) async {
  final controlled = [
    for (final (:profileId, :policy) in ref.watch(
      controlledPoliciesNowProvider,
    ))
      if (policy.controlRoutes.isNotEmpty)
        ControlledRules.of(profileId, before: policy, after: policy),
  ];
  if (controlled.isEmpty) return const [];
  return (await ref.watch(controlReviewerProvider)(controlled)).checks;
}

typedef HeldReview = ({HeldUpdate held, RuleGroup group, ControlReview review});

/// The update the category [groupId] is kept from, judged by the rules as they
/// are now. Null where nothing is held.
@riverpod
Future<HeldReview?> heldUpdateReview(Ref ref, String groupId) async {
  final policies = ref.watch(controlledPoliciesNowProvider);
  final reviewer = ref.watch(controlReviewerProvider);
  final checks = await ref.watch(listChecksControllerProvider.future);
  final held = checks[groupId]?.held;
  if (held == null) return null;
  for (final (profileId: _, :policy) in policies) {
    final group = policy.groupOf(groupId);
    if (group == null) continue;
    final review = await reviewer(
      controlledByUpdate(policies, groupId, held.set),
      current: policy.rulesOf(groupId),
      arriving: held.set.rules,
    );
    return (held: held, group: group, review: review);
  }
  return null;
}

typedef HeldCategory = ({RuleGroup group, HeldUpdate held});

/// The held updates of the categories the policies still have, the longest
/// waiting first.
@riverpod
List<HeldCategory> heldUpdates(Ref ref) {
  final checks =
      ref.watch(listChecksControllerProvider).value ??
      const <String, ListCheck>{};
  final groups = <String, RuleGroup>{
    for (final (profileId: _, :policy)
        in ref.watch(controlledPoliciesNowProvider).reversed)
      for (final group in policy.groups) group.id: group,
  };
  return [
    for (final MapEntry(key: id, value: check) in checks.entries)
      if ((groups[id], check.held) case (final group?, final held?))
        (group: group, held: held),
  ]..sort((one, other) => one.held.since.compareTo(other.held.since));
}
