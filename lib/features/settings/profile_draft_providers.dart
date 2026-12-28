import 'package:meta/meta.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/platform/system_channel.dart';
import '../../data/traffic/control_routes.dart';
import '../../data/traffic/profile_policy.dart';
import '../../data/settings/profile_draft.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/live_answer.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../home/connection_providers.dart';
import '../home/live_reconfigure_providers.dart';
import '../servers/servers_providers.dart';
import '../traffic/apps_providers.dart';
import '../traffic/control_routes_providers.dart';
import '../traffic/traffic_providers.dart';
import 'settings_profiles_providers.dart';

part 'profile_draft_providers.g.dart';

const AppLogger _logger = AppLogger('profiles');

/// Where the applying of one profile's draft stands.
@immutable
final class DraftApplying {
  const DraftApplying({this.busy = false, this.refused = false, this.waitsFor});

  final bool busy;

  /// The session would not take the draft as it stands.
  final bool refused;
  final LiveWait? waitsFor;
}

enum DraftOutcome {
  applied,

  /// The session keeps its settings, and nothing is stored.
  refused,

  /// The session took the edits and the store did not. The stored settings
  /// go back to it as any edit does, and the draft stays.
  takenNotStored,
}

/// Applies the draft of profile [id]: one offer to the session, one write.
@riverpod
class ProfileDraftApplying extends _$ProfileDraftApplying {
  @override
  DraftApplying build(String id) {
    ref.listen(profileDraftsProvider, (previous, next) {
      if (state.refused && !identical(previous?[id], next[id])) {
        state = DraftApplying(busy: state.busy);
      }
    });
    return const DraftApplying();
  }

  /// The session is asked first, and nothing is stored unless it agrees.
  Future<Result<DraftOutcome>> apply() => _busy((drafts) async {
    if (await drafts.check(id) case Failure(:final failure)) {
      return Result.failure(failure);
    }
    Result<void>? stored;
    final draft = ref.read(profileDraftProvider(id))?.draft;
    Future<void> store() async => stored = await drafts.store(id, taken: draft);
    switch (await _offer(draft, store)) {
      case OfferRefused(:final waitsFor):
        state = DraftApplying(refused: true, waitsFor: waitsFor);
        return const Result.success(DraftOutcome.refused);
      case OfferUnasked():
        await store();
        if (stored case Failure(:final failure)) return Result.failure(failure);
      case _:
        if (stored case Failure(:final failure)) {
          _logger.failure('A draft the session took was not stored', failure);
          return const Result.success(DraftOutcome.takenNotStored);
        }
    }
    return const Result.success(DraftOutcome.applied);
  });

  /// Stores the draft for the next connection, or raises that one at once
  /// with [reconnect].
  Future<Result<void>> store({required bool reconnect}) => _busy((
    drafts,
  ) async {
    final stored = await drafts.store(id);
    if (stored is Success<void> && reconnect) {
      await ref.read(connectionStateControllerProvider.notifier).reconnect();
    }
    return stored;
  });

  /// Kept alive to the end: a screen closed meanwhile must not leave the
  /// session with edits nobody stores.
  Future<T> _busy<T>(Future<T> Function(ProfileDrafts drafts) work) async {
    final held = ref.keepAlive();
    state = const DraftApplying(busy: true);
    try {
      return await work(ref.read(profileDraftsProvider.notifier));
    } finally {
      if (ref.mounted && state.busy) state = const DraftApplying();
      held.close();
    }
  }

  /// A draft no config can be built from is one the session cannot take.
  Future<LiveOffer> _offer(
    ProfileDraft? draft,
    Future<void> Function() store,
  ) async {
    if (draft == null) return const OfferUnasked();
    final up =
        ref.read(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    return switch (ref.read(
      draftTunnelConfigProvider((standard: null, profile: draft.edited)),
    )) {
      Success(:final value) =>
        ref.read(liveReconfigureProvider.notifier).offer(value, store: store),
      Failure() when up && ref.read(profileCarriesSessionProvider(id)) =>
        const OfferRefused(null),
      _ => const OfferUnasked(),
    };
  }
}

/// The servers a session of which runs under profile [id], in the order of the
/// list.
@riverpod
List<Server> profileServers(Ref ref, String id) {
  final profiles = ref.watch(settingsProfilesControllerProvider).value;
  final servers = ref.watch(serversControllerProvider).value;
  if (profiles == null || servers == null) return const [];
  final ServerCatalog catalog = servers.catalog;
  return [
    for (final server in servers.servers)
      if (sessionProfile(profiles, catalog, server)?.id == id) server,
  ];
}

/// Whether the session now up runs under profile [id].
@riverpod
bool profileCarriesSession(Ref ref, String id) =>
    ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected &&
    ref.watch(sessionOnActiveServerProvider) &&
    ref.watch(activeSettingsProfileProvider)?.id == id;

/// What a session under profile [id] runs by, as stored and as the draft would
/// leave it.
@riverpod
({TrafficPolicy before, TrafficPolicy after})? profileDraftPolicies(
  Ref ref,
  String id,
) {
  final standard = ref.watch(trafficPolicyControllerProvider).value;
  final view = ref.watch(profileDraftProvider(id));
  if (standard == null || view == null) return null;
  TrafficPolicy under(SettingsProfile profile) => TrafficPolicy.of(
    device: standard.device,
    session: profile.over(standard.session),
  );
  return (before: under(view.stored), after: under(view.draft.edited));
}

/// The control names the draft of profile [id] sends another way, or leaves
/// with no certain one.
@riverpod
Future<List<ControlCheck>> profileDraftControls(Ref ref, String id) async {
  final policies = ref.watch(profileDraftPoliciesProvider(id));
  if (policies == null || policies.before.controlRoutes.isEmpty) {
    return const [];
  }
  final review = await ref.watch(controlReviewerProvider)([
    ControlledRules.of(
      id,
      before: _inForce(policies.before),
      after: _inForce(policies.after),
    ),
  ]);
  return [
    for (final check in review.checks)
      if (check.turned || check.lost) check,
  ];
}

/// The check reads the rules whether they are on or not.
TrafficPolicy _inForce(TrafficPolicy policy) => policy.rulesEnabled
    ? policy
    : policy.copyWith(rules: const [], defaultDirection: RuleDirection.tunnel);

typedef MovedApp = ({InstalledApp app, RuleDirection now});

/// The installed Android apps the draft of profile [id] sends another way, by
/// the application lists alone. An app kept off the network is in neither way.
@riverpod
List<MovedApp> profileDraftApps(Ref ref, String id) {
  final policies = ref.watch(profileDraftPoliciesProvider(id));
  if (policies == null) return const [];
  final before = policies.before.appRouting(onDesktop: false);
  final after = policies.after.appRouting(onDesktop: false);
  final groups = ref.watch(uidGroupsProvider);
  final moved = <MovedApp>[];
  for (final app
      in ref.watch(installedAppsProvider).value ?? const <InstalledApp>[]) {
    final sharing = [
      for (final member in groups[app.packageName] ?? [app]) member.packageName,
    ];
    final now = after.sendsGroupThroughTunnel(sharing);
    if (before.sendsGroupThroughTunnel(sharing) == now) continue;
    moved.add((
      app: app,
      now: now ? RuleDirection.tunnel : RuleDirection.bypass,
    ));
  }
  return moved..sort(
    (one, other) =>
        one.app.label.toLowerCase().compareTo(other.app.label.toLowerCase()),
  );
}
