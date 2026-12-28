import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/ip/subnet.dart';
import '../../core/result.dart';
import '../../data/platform/host_capabilities.dart' as capabilities;
import '../../data/platform/system_channel.dart';
import '../../data/settings/profile_draft.dart';
import '../../data/storage/storage_providers.dart';
import '../../data/traffic/app_group_reach.dart';
import '../../data/traffic/app_way.dart';
import '../../data/traffic/control_routes.dart';
import '../../data/traffic/kill_switch_pair.dart';
import '../../data/traffic/local_network_set.dart';
import '../../data/traffic/profile_policy.dart';
import '../../data/traffic/rule_source_fetcher.dart';
import '../../data/traffic/rule_translation.dart';
import '../../data/traffic/site_list_codec.dart';
import '../../data/traffic/source_lists.dart';
import '../../data/traffic/traffic_policy_codec.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/held_update.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_policy_edits.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../domain/traffic/traffic_selector.dart';
import '../home/connection_providers.dart';
import '../networks/trusted_networks_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/proxy_providers.dart';
import '../settings/settings_profiles_providers.dart';
import '../settings/settings_providers.dart';
import 'list_checks_providers.dart';
import 'rule_list_providers.dart';
import 'split_driver_providers.dart';

part 'traffic_providers.g.dart';

const AppLogger _logger = AppLogger('traffic');

/// True where the app can own the routing table and the firewall.
@Riverpod(keepAlive: true)
bool onDesktopHost(Ref ref) => capabilities.onDesktopHost;

@Riverpod(keepAlive: true)
bool waitForNetworkSupported(Ref ref) => capabilities.waitForNetworkSupported;

/// Android alone: on the desktop the engine's socket is created by
/// `amneziawg-windows`, and reaching it would mean forking that file.
@Riverpod(keepAlive: true)
bool dualPathSupported(Ref ref) => Platform.isAndroid;

/// The desktop service turns DNS answers into routes. Android classifies flows.
@Riverpod(keepAlive: true)
bool nameRouting(Ref ref) => capabilities.nameRoutingSupported;

/// Replaced in tests, which must not wait for a network.
@Riverpod(keepAlive: true)
RuleSourceFetch ruleSourceFetch(Ref ref) =>
    (url) => fetchRuleSourceWithin(url, via: ref.read(ownFetchProxyProvider));

/// Its own provider, so a test about lists need not build the tunnel stack.
@Riverpod(keepAlive: true)
bool tunnelIsUp(Ref ref) =>
    ref.watch(connectionStateControllerProvider) == ConnectionStatus.connected;

/// The policies a fetched list is written to, as they were when it was held
/// against them.
typedef _JudgedPolicies = ({
  TrafficPolicy standard,
  SettingsProfiles? profiles,
});

/// What an undo puts back, and the settings it was taken from.
typedef Undoable<T> = ({T taken, SettingsTarget from});
typedef MovedPlaces = Undoable<TrafficPlaces>;

/// Why a profile an edit of many was meant for was left as it stood.
enum AppWaySkip { gone, inherits, wouldEmpty }

/// What an edit of several app lists came to. [standardFailure] is set where
/// the profiles were written and the standard settings were not.
typedef AppWayOutcome = ({
  Map<SettingsTarget, AppWayChange> made,
  Map<SettingsTarget, AppWaySkip> skipped,
  AppFailure? standardFailure,
});

typedef _AppListsWritten = ({
  Map<SettingsTarget, AppWaySkip> skipped,
  AppFailure? standardFailure,
});

/// A removed app group with every list its apps left: those of the profiles by
/// profile id, and of the drafts as they were.
typedef AppGroupRemoval = ({
  RemovedAppGroup group,
  Map<String, SessionApps> lists,
  Map<String, ProfileDraft> drafts,
});

const _blockedAppPauseLength = Duration(minutes: 15);

/// The pauses of blocked apps not over yet, read again when the soonest ends.
@riverpod
Map<String, DateTime> blockedAppPausesNow(Ref ref) {
  final pauses =
      ref.watch(trafficPolicyControllerProvider).value?.blockedAppPauses ??
      const <String, DateTime>{};
  final now = DateTime.now();
  final running = {
    for (final MapEntry(:key, :value) in pauses.entries)
      if (value.isAfter(now)) key: value,
  };
  if (running.isNotEmpty) {
    final soonest = running.values.reduce(_sooner);
    final timer = Timer(soonest.difference(now), ref.invalidateSelf);
    ref.onDispose(timer.cancel);
  }
  return running;
}

DateTime _sooner(DateTime left, DateTime right) =>
    left.isBefore(right) ? left : right;

/// Empty, and told apart from a stored empty policy by identity: a store that
/// did not read says nothing about the modes chosen.
final TrafficPolicy unreadTrafficPolicy = TrafficPolicy();

@Riverpod(keepAlive: true)
class TrafficPolicyController extends _$TrafficPolicyController {
  Future<void>? _sweep;

  /// Read, change and save run whole, one change at a time, or two changes
  /// begun together would start from the same policy and the later drops the earlier.
  Future<void> _edits = Future<void>.value();

  /// The latest fetch begun for each category: the sweep and the button may
  /// fetch one list at once, and an earlier answer arriving last would put
  /// the older list back.
  final Map<String, int> _fetches = {};

  @override
  Future<TrafficPolicy> build() async {
    final repository = await ref.watch(trafficRepositoryProvider.future);
    final policy = switch (await repository.load()) {
      Success(:final value) => value,
      Failure() => unreadTrafficPolicy,
    };
    if (!identical(policy, unreadTrafficPolicy)) unawaited(_moveInlineLists());
    return policy;
  }

  Future<Result<void>> addRule(TrafficRule rule) =>
      _mutate((policy) => policy.withRule(rule));

  /// See [RuleImport].
  Future<Result<void>> importRules(
    List<TrafficRule> rules, {
    required bool replace,
    RuleGroup? into,
  }) => applyRuleEdit(RuleImport(rules, replace: replace, into: into));

  /// One write, whatever the edit touches.
  Future<Result<void>> applyRuleEdit(RuleEdit edit, {SettingsTarget? target}) =>
      _mutate(edit.applyTo, target: target);

  Future<Result<void>> editFavorites(
    List<String> Function(List<String> favorites) edit,
  ) => _mutate(
    (policy) => policy.withFavorites(acceptedFavorites(edit(policy.favorites))),
  );

  Future<Result<void>> removeRule(TrafficRule rule) =>
      _mutate((policy) => policy.withoutRule(rule));

  /// Succeeds with what went and where it stood, for [putBackRules].
  Future<Result<Undoable<List<RemovedRule>>>> removeRules(
    Set<TrafficRule> rules,
  ) => _taking(
    (policy) => [
      for (final (index, rule) in policy.rules.indexed)
        if (rules.contains(rule)) (index: index, rule: rule),
    ],
    (policy) => policy.withoutRules(rules),
  );

  /// [into] may be a category made for the move. Null takes the rules out of
  /// theirs.
  Future<Result<MovedPlaces>> moveRules(
    Set<TrafficRule> rules,
    RuleGroup? into,
  ) => _taking(
    (policy) => policy.placesOf(rules: rules),
    (policy) => (into == null ? policy : policy.withGroup(into)).withRulesMoved(
      rules,
      into?.id,
    ),
  );

  /// Undoes a move these places were taken before.
  Future<Result<void>> putPlacesBack(MovedPlaces moved) => _mutate(
    (policy) => policy.withPlacesBack(moved.taken),
    target: moved.from,
  );

  Future<Result<void>> putBackRules(Undoable<List<RemovedRule>> removed) =>
      _mutate(
        (policy) => policy.withRulesPutBack(removed.taken),
        target: removed.from,
      );

  Future<Result<void>> toggleRule(TrafficRule rule, {required bool enabled}) =>
      _mutate((policy) => policy.withRule(rule.copyWith(enabled: enabled)));

  Future<Result<void>> addGroup(String name) =>
      _mutate((policy) => policy.withGroup(RuleGroup.named(name)));

  /// Fetches at once: a list arriving next start looks like a broken category.
  Future<Result<void>> addRuleSource({
    required String name,
    required RuleSource source,
  }) async {
    final group = RuleGroup.named(name, source: source);
    final stored = await _mutate((policy) => policy.withGroup(group));
    if (stored case Failure()) return stored;
    return refreshSource(group);
  }

  /// The category is looked up again by id when the answer arrives: it may have
  /// changed meanwhile. [automatic] skips a down tunnel silently.
  Future<Result<void>> refreshSource(
    RuleGroup group, {
    bool automatic = false,
  }) async {
    // A sweep outliving its container: nothing is left to store the list in.
    if (!ref.mounted) return const Result.success(null);
    final source = group.source;
    final url = source == null ? null : ruleSourceUrl(source.url);
    if (source == null || url == null) return const Result.success(null);

    if (source.viaTunnel && !ref.read(tunnelIsUpProvider)) {
      return automatic
          ? const Result.success(null)
          : _sourceFailed(group, RuleSourceFailure.notConnected);
    }

    final fetch = _fetches[group.id] = (_fetches[group.id] ?? 0) + 1;
    bool outrun() => !ref.mounted || _fetches[group.id] != fetch;

    final fetched = await ref.read(ruleSourceFetchProvider)(url);
    if (outrun()) return const Result.success(null);
    final body = fetched.body;
    if (body == null) {
      return _sourceFailed(
        group,
        fetched.failure ?? RuleSourceFailure.unreachable,
      );
    }

    final read = await readSourceLists(body, direction: source.direction);
    if (outrun()) return const Result.success(null);
    final lists = read.lists;
    if (lists == null) {
      return _sourceFailed(group, read.failure ?? RuleSourceFailure.unreadable);
    }
    final files = ref.read(ruleListFilesProvider.notifier);
    try {
      if (!await files.keep(lists.lists)) {
        return const Result.failure(
          StorageFailure(StorageFailureReason.writeFailed),
        );
      }
      if (outrun()) return const Result.success(null);
      return await _takeOrHold(
        group.id,
        ruleListSetOf(lists),
        automatic: automatic,
        outrun: outrun,
      );
    } finally {
      files.settled(lists.lists);
    }
  }

  /// Takes [set] into every copy of the category, or holds it back from all when
  /// it turns a control route in one. An [automatic] fetch passes over the very
  /// set that was answered with «keep the old one».
  Future<Result<void>> _takeOrHold(
    String groupId,
    RuleListSet set, {
    required bool automatic,
    required bool Function() outrun,
  }) async {
    const done = Result<void>.success(null);
    final checks = ref.read(listChecksControllerProvider.notifier);
    while (true) {
      final policies = await _policiesNow();
      final skipped = automatic ? await checks.skippedOf(groupId) : null;
      final (:turns, :digest) = await _judged(
        policies,
        groupId,
        set,
        skipped: skipped,
      );
      if (outrun()) return done;
      final now = DateTime.now();
      final passedOver = skipped != null && skipped == digest;
      final settled = await _mutateJudged(
        policies,
        (policy) => turns || passedOver
            ? _withoutFailure(policy, groupId)
            : set.takenBy(policy, groupId, fetchedAt: now),
      );
      // A policy changed meanwhile, so the comparison says nothing about it.
      if (settled == null) {
        if (outrun()) return done;
        continue;
      }
      if (settled is Failure<void>) return settled;
      if (passedOver) return checks.passOver(groupId, now);
      return turns && digest != null
          ? checks.hold(groupId, set, digest, now)
          : checks.forget(groupId);
    }
  }

  /// The digest is read only when a held or a skipped set is told by it.
  Future<({bool turns, String? digest})> _judged(
    _JudgedPolicies policies,
    String groupId,
    RuleListSet set, {
    required String? skipped,
  }) async {
    final (:standard, :profiles) = policies;
    final ownRoutes =
        profiles?.profiles.any(
          (profile) => profile.rules?.controlRoutes.isNotEmpty ?? false,
        ) ??
        false;
    final controlled = !standard.checksListUpdates
        ? const <ControlledRules>[]
        : [
            for (final rules in controlledByUpdate(
              controlledPolicies(
                standard,
                ownRoutes && ref.read(profilesEnabledControllerProvider)
                    ? profiles
                    : null,
              ),
              groupId,
              set,
            ))
              if (rules.routes.isNotEmpty) rules,
          ];
    if (controlled.isEmpty && skipped == null) {
      return (turns: false, digest: null);
    }
    final (:checks, :setDigest) = await checkControlRoutes(
      controlled,
      ref.read(ruleListReaderProvider),
      set: set,
    );
    return (turns: checks.any((check) => check.turned), digest: setDigest);
  }

  Future<_JudgedPolicies> _policiesNow() async => (
    standard: state.value ?? await future,
    profiles: await _readableProfiles(),
  );

  /// Profiles that did not read may hold a category nothing else names.
  Future<void> _forgetGoneChecks() async {
    final (:standard, :profiles) = await _policiesNow();
    if (!ref.mounted || profiles == null) return;
    await ref.read(listChecksControllerProvider.notifier).retain({
      for (final group in standard.groups) group.id,
      for (final profile in profiles.profiles)
        for (final group in [...?profile.rules?.groups]) group.id,
    });
  }

  static TrafficPolicy _withoutFailure(TrafficPolicy policy, String groupId) {
    final group = policy.groupOf(groupId);
    final source = group?.source;
    return group == null || source?.failure == null
        ? policy
        : policy.withGroup(
            group.copyWith(source: source?.copyWith(clearFailure: true)),
          );
  }

  /// Takes the update [shown] on a screen. False when another has been held in
  /// its place meanwhile.
  Future<Result<bool>> acceptHeldUpdate(
    String groupId,
    HeldUpdate shown,
  ) async {
    final checks = ref.read(listChecksControllerProvider.notifier);
    final held = await checks.heldOf(groupId);
    if (held == null || held.digest != shown.digest) {
      return const Result.success(false);
    }
    final taken = await _mutateEverywhere(
      (policy) => held.set.takenBy(policy, groupId, fetchedAt: held.fetchedAt),
    );
    if (taken case Failure(:final failure)) return Result.failure(failure);
    return switch (await checks.forget(groupId)) {
      Success() => const Result.success(true),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  /// A rule of one's own for the name an update turns, in the rules it turns it
  /// under.
  Future<Result<void>> pinControlRoute(ControlCheck check) => _mutate(
    (policy) => switch (ruleKeeping(check)) {
      final rule? => policy.withRule(rule),
      null => policy,
    },
    target: (profileId: check.profileId),
    inForce: true,
  );

  /// Null leaves [name] among the favorites with nothing expected of it.
  Future<Result<void>> setControlRoute(
    String name,
    RuleDirection? way, {
    required SettingsTarget target,
  }) => _mutate(
    (policy) => policy.withControlRoute(name, way),
    target: target,
    inForce: true,
  );

  Future<Result<void>> removeControlName(
    String name, {
    required SettingsTarget target,
  }) => _mutate(
    (policy) => policy.favorites.contains(name)
        ? policy.withFavorites([
            for (final favorite in policy.favorites)
              if (favorite != name) favorite,
          ])
        : policy,
    target: target,
    inForce: true,
  );

  Future<Result<void>> setChecksListUpdates({required bool enabled}) => _mutate(
    (policy) => policy.copyWith(checksListUpdates: enabled),
    target: (profileId: null),
  );

  /// Names and zones a category kept in the policy before lists became files
  /// move there once, with no network. A failure leaves them in force.
  Future<void> _moveInlineLists() {
    final moved = _edits.then((_) async {
      try {
        final standard = state.value ?? await future;
        await _moveLists(
          standard,
          (moved) => _applyToStandard(
            (current) => identical(current, standard) ? moved : current,
          ),
        );
        final profiles = await _readableProfiles();
        for (final profile in [...?profiles?.profiles]) {
          final rules = profile.rules;
          if (rules == null) continue;
          final before = jsonEncode(encodeSessionRules(rules));
          await _moveLists(
            TrafficPolicy.of(session: SessionPolicy(rules: rules)),
            (moved) => ref
                .read(settingsProfilesControllerProvider.notifier)
                .editProfile(
                  profile.id,
                  (stored) => switch (stored.rules) {
                    final current?
                        when jsonEncode(encodeSessionRules(current)) ==
                            before =>
                      stored.copyWith(rules: moved.session.rules),
                    _ => stored,
                  },
                ),
          );
        }
      } on Object catch (error) {
        _logger.warning('The lists kept in the policy stay there', error);
      }
    });
    _edits = moved.then((_) {}, onError: (Object _) {});
    return moved;
  }

  /// Hands [store] the [policy] with each fetched category's names and zones
  /// in files, which stay held until it is done. Nothing inline, no call.
  Future<void> _moveLists(
    TrafficPolicy policy,
    Future<Object?> Function(TrafficPolicy moved) store,
  ) async {
    var moved = policy;
    final files = ref.read(ruleListFilesProvider.notifier);
    final held = <SourceListPart>[];
    try {
      for (final group in policy.groups) {
        final source = group.source;
        if (source == null) continue;
        final rules = policy.rulesOf(group.id);
        if (!rules.any(goesIntoListFile) ||
            rules.any((rule) => rule.kind == RuleKind.list)) {
          continue;
        }
        final lists = await Isolate.run(
          () => splitSourceRules(rules, source.direction),
        );
        held.addAll(lists.lists);
        if (!await files.keep(lists.lists)) {
          _logger.warning('A category kept its names in the policy');
          continue;
        }
        moved = ruleListSetOf(lists).takenBy(moved, group.id);
      }
      if (!identical(moved, policy)) await store(moved);
    } finally {
      files.settled(held);
    }
  }

  /// Sequential, on a possibly metered link. A sweep under way is joined, since
  /// start-up and the hourly tick can coincide.
  Future<void> refreshStaleSources() =>
      _sweep ??= _sweepStaleSources().whenComplete(() => _sweep = null);

  Future<void> _sweepStaleSources() async {
    final now = DateTime.now();
    final checks = await ref.read(listChecksControllerProvider.future);
    await _fetchEach(
      (group, source) =>
          source.isStale(now, checkedAt: checks[group.id]?.checkedAt),
      automatic: true,
    );
  }

  /// The categories whose list never arrived, as after a restore, whatever
  /// their schedule. A failure shows on the category as a fetch by hand does.
  Future<void> fetchUnfetched() => _fetchEach(
    (_, source) => source.updatedAt == null && source.lists.isEmpty,
    automatic: false,
  );

  Future<void> _fetchEach(
    bool Function(RuleGroup group, RuleSource source) wanted, {
    required bool automatic,
  }) async {
    final policy = await future;
    final profiles = await _readableProfiles();
    final seen = <String>{};
    for (final group in [
      ...policy.groups,
      for (final profile in [...?profiles?.profiles]) ...?profile.rules?.groups,
    ]) {
      if (!seen.add(group.id)) continue;
      if (!ref.mounted) return;
      if (group.source case final source? when wanted(group, source)) {
        await refreshSource(group, automatic: automatic);
      }
    }
    if (ref.mounted) await _forgetGoneChecks();
  }

  Future<Result<void>> setSourceSchedule(
    RuleGroup group,
    RuleSourceSchedule schedule,
  ) => _editSource(group, (source) => source.copyWith(schedule: schedule));

  Future<Result<void>> setSourceViaTunnel(
    RuleGroup group, {
    required bool viaTunnel,
  }) => _editSource(group, (source) => source.copyWith(viaTunnel: viaTunnel));

  Future<Result<void>> _editSource(
    RuleGroup group,
    RuleSource Function(RuleSource source) change,
  ) => _mutate((policy) {
    final current = policy.groupOf(group.id);
    final source = current?.source;
    if (current == null || source == null) return policy;
    return policy.withGroup(current.copyWith(source: change(source)));
  });

  Future<Result<void>> _sourceFailed(
    RuleGroup group,
    RuleSourceFailure failure,
  ) async {
    final stored = await _mutateEverywhere((policy) {
      final current = policy.groupOf(group.id);
      final source = current?.source;
      if (current == null || source == null) return policy;
      return policy.withGroup(
        current.copyWith(source: source.copyWith(failure: failure)),
      );
    });
    if (stored is Failure || !failure.isOfContent || !ref.mounted) {
      return stored;
    }
    return ref
        .read(listChecksControllerProvider.notifier)
        .refuse(group.id, DateTime.now());
  }

  Future<Result<void>> saveSelector(TrafficSelector selector) =>
      _mutate((policy) => policy.withSelector(selector));

  /// Succeeds with the policy it left, for [putBackSelector].
  Future<Result<Undoable<RemovedSelector>>> removeSelector(String id) =>
      _taking(
        (policy) => (id: id, before: policy),
        (policy) => policy.withoutSelector(id),
      );

  Future<Result<void>> putBackSelector(Undoable<RemovedSelector> removed) =>
      _mutate(
        (policy) => policy.withSelectorPutBack(removed.taken),
        target: removed.from,
      );

  Future<Result<void>> setGroupSelector(String groupId, String? selectorId) =>
      _mutate((policy) => policy.withGroupSelector(groupId, selectorId));

  Future<Result<void>> renameGroup(RuleGroup group, String name) =>
      _mutate((policy) => policy.withGroup(group.copyWith(name: name)));

  /// By id, so a rename stored meanwhile is kept.
  Future<Result<void>> toggleGroup(String groupId, {required bool enabled}) =>
      _mutate((policy) {
        final current = policy.groupOf(groupId);
        return current == null
            ? policy
            : policy.withGroup(current.copyWith(enabled: enabled));
      });

  Future<Result<void>> setGroupIcon(String groupId, ChosenIcon icon) =>
      _mutate((policy) {
        final current = policy.groupOf(groupId);
        return current == null
            ? policy
            : policy.withGroup(current.copyWith(icon: icon));
      });

  /// [groupId] null files the rule under no category at all.
  Future<Result<MovedPlaces>> placeRules(
    List<TrafficRule> rules,
    TrafficRule beside, {
    required bool after,
  }) => _taking(
    (policy) => policy.placesOf(rules: rules),
    (policy) => policy.withRulesPlaced(rules, beside, after: after),
  );

  Future<Result<MovedPlaces>> placeGroup(
    String id,
    String beside, {
    required bool after,
  }) => _taking(
    (policy) => policy.placesOf(ruleGroups: [id]),
    (policy) => policy.withGroupPlaced(id, beside, after: after),
  );

  Future<Result<void>> setRuleGroup(TrafficRule rule, String? groupId) =>
      _mutate(
        (policy) => policy.withRule(
          rule.copyWith(groupId: groupId, clearGroup: groupId == null),
        ),
      );

  Future<Result<void>> setRulesEnabled({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(rulesEnabled: enabled));

  Future<Result<void>> setDefaultDirection(RuleDirection direction) =>
      _mutate((policy) => policy.copyWith(defaultDirection: direction));

  Future<Result<void>> setDomainStrategy(DomainStrategy strategy) =>
      _mutate((policy) => policy.copyWith(domainStrategy: strategy));

  Future<Result<void>> setAppPackages(List<String> packages) =>
      _mutate((policy) => policy.withAppPackages(packages));

  /// Succeeds with the other lists the apps left, see [_wakingNowhere].
  Future<Result<AppListsNamed>> bypassApps(
    Set<String> apps, {
    required bool onDesktop,
  }) => _wakingNowhere(
    (policy) => policy.withAppsBypassed(apps, onDesktop: onDesktop),
    onDesktop: onDesktop,
  );

  /// Into the list in the meaning it has now. A list not in force is turned on
  /// as «all except». Succeeds as [bypassApps] does.
  Future<Result<AppListsNamed>> listApp(
    String app, {
    required bool onDesktop,
  }) => _wakingNowhere(
    (policy) => policy.withAppListed(app, onDesktop: onDesktop),
    onDesktop: onDesktop,
  );

  /// [change] to the edited list, and the apps it takes out of a group switched
  /// off leave every other list that holds them: they did not act there, and
  /// out of the group they would.
  Future<Result<AppListsNamed>> _wakingNowhere(
    TrafficPolicy Function(TrafficPolicy policy) change, {
    required bool onDesktop,
  }) {
    final into = _editedNow();
    return _serial(() async {
      final before = state.value ?? await future;
      const AppListsNamed none = (lists: {}, blocked: false);
      Future<Result<AppListsNamed>> made(AppListsNamed left) async =>
          switch (await _apply(change, into, inForce: false)) {
            Success() => Result.success(left),
            Failure(:final failure) => Result.failure(failure),
          };
      final profile = switch (into.profileId) {
        final id? => ref.read(profileUnderEditProvider(id)),
        null => null,
      };
      if (into.profileId != null && profile?.apps == null) return made(none);

      final view = profile == null ? before : profileView(before, profile);
      final filed = change(view).appGroupOf;
      final leaving = {
        for (final MapEntry(key: app, value: group) in view.appGroupOf.entries)
          if (!filed.containsKey(app) && !view.isAppGroupEnabled(group)) app,
      };
      if (leaving.isEmpty) return made(none);
      final profiles = await _readableProfiles();
      if (profiles == null) {
        return const Result.failure(
          StorageFailure(StorageFailureReason.unreadable),
        );
      }
      final drafts = ref.read(profileDraftsProvider);
      final (:lists, :blocked) = listsHolding(
        leaving,
        policy: before,
        profiles: [
          ...profiles.profiles,
          for (final draft in drafts.values) draft.edited,
        ],
        onDesktop: onDesktop,
      );
      final AppListsNamed left = (
        lists: lists.difference({into.profileId}),
        blocked: blocked,
      );

      final taken = <String, SessionApps>{};
      final written = await _changeAppLists(
        (id, apps) {
          if (id == into.profileId && !drafts.containsKey(id)) return apps;
          final kept = apps.without(leaving);
          if (!identical(kept, apps)) taken[id] = apps;
          return kept;
        },
        (id, draft) =>
            _draftWithout(draft, leaving, keepsEdited: id == into.profileId),
      );
      if (written case Failure(:final failure)) return Result.failure(failure);
      var result = into.profileId == null
          ? const Result<void>.success(null)
          : await _applyToStandard(
              (policy) => policy.withoutApps(leaving),
              undoable: true,
            );
      if (result is Success<void>) {
        result = await _apply(change, into, inForce: false);
      }
      if (result case Failure(:final failure)) {
        await _applyToStandard((_) => before, undoable: true);
        await _returnAppLists(taken, drafts, leaving);
        return Result.failure(failure);
      }
      return Result.success(left);
    });
  }

  static ProfileDraft _draftWithout(
    ProfileDraft draft,
    Set<String> apps, {
    bool keepsEdited = false,
  }) {
    SettingsProfile change(SettingsProfile profile) =>
        _withAppsChanged(profile, (listed) => listed.without(apps));
    return ProfileDraft(
      base: change(draft.base),
      edited: keepsEdited ? draft.edited : change(draft.edited),
    );
  }

  Future<Result<void>> unlistApps(
    Set<String> apps, {
    required bool onDesktop,
  }) =>
      _mutate((policy) => policy.withAppsUnlisted(apps, onDesktop: onDesktop));

  /// [edit] in each of [targets], judged by the lists and the device as stored
  /// at the write. An «only these» list it would leave empty is passed over
  /// unless it is among [mayEmpty].
  Future<Result<AppWayOutcome>> sendApps(
    AppWayEdit edit, {
    required Set<SettingsTarget> targets,
    required Set<SettingsTarget> mayEmpty,
  }) async {
    final made = <SettingsTarget, AppWayChange>{};
    final emptied = <SettingsTarget>{};
    final written = await _writeAppLists(targets, (target, apps, device) {
      final change = appWayChange(apps, device, edit);
      if (change.reverses && !mayEmpty.contains(target)) {
        emptied.add(target);
        return apps;
      }
      if (change.changes) made[target] = change;
      return change.after;
    });
    switch (written) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(value: (:final skipped, :final standardFailure)):
        if (standardFailure != null) made.remove((profileId: null));
        return Result.success((
          made: made,
          skipped: {
            ...skipped,
            for (final target in emptied) target: AppWaySkip.wouldEmpty,
          },
          standardFailure: standardFailure,
        ));
    }
  }

  /// Takes back every list [sendApps] changed.
  Future<Result<AppWayOutcome>> takeBackApps(
    Map<SettingsTarget, AppWayChange> made, {
    required bool onDesktop,
  }) async {
    final written = await _writeAppLists(
      made.keys.toSet(),
      (target, apps, device) => switch (made[target]) {
        final change? => withAppWayUndone(
          apps,
          device,
          change,
          onDesktop: onDesktop,
        ),
        null => apps,
      },
    );
    return switch (written) {
      Failure(:final failure) => Result.failure(failure),
      Success(value: (:final skipped, :final standardFailure)) =>
        Result.success((
          made: const {},
          skipped: skipped,
          standardFailure: standardFailure,
        )),
    };
  }

  /// The profiles go first and in one write: refused, it leaves the standard
  /// settings untried, so a failure always means nothing has changed.
  Future<Result<_AppListsWritten>> _writeAppLists(
    Set<SettingsTarget> targets,
    SessionApps Function(
      SettingsTarget target,
      SessionApps apps,
      DevicePolicy device,
    )
    change,
  ) {
    const standard = (profileId: null);
    final result = _edits.then<Result<_AppListsWritten>>((_) async {
      final device = (state.value ?? await future).device;
      final skipped = <SettingsTarget, AppWaySkip>{};
      final ids = {for (final target in targets) ?target.profileId};
      if (ids.isNotEmpty) {
        final written = await ref
            .read(settingsProfilesControllerProvider.notifier)
            .reviseProfiles((stored) {
              var revised = stored;
              for (final id in ids) {
                final target = (profileId: id);
                final profile = stored.byId(id);
                final apps = profile?.apps;
                if (profile == null || apps == null) {
                  skipped[target] = profile == null
                      ? AppWaySkip.gone
                      : AppWaySkip.inherits;
                  continue;
                }
                final changed = change(target, apps, device);
                if (identical(changed, apps)) continue;
                revised = revised.withProfile(profile.copyWith(apps: changed));
              }
              return identical(revised, stored) ? null : revised;
            });
        if (written case Failure(:final failure)) {
          return Result.failure(failure);
        }
      }
      AppFailure? standardFailure;
      if (targets.contains(standard)) {
        final written = await _applyToStandard((policy) {
          final SessionPolicy(:rules, :apps, :dns) = policy.session;
          final changed = change(standard, apps, policy.device);
          return identical(changed, apps)
              ? policy
              : TrafficPolicy.of(
                  device: policy.device,
                  session: SessionPolicy(rules: rules, apps: changed, dns: dns),
                );
        }, undoable: true);
        if (written case Failure(:final failure)) {
          if (ids.isEmpty) return Result.failure(failure);
          standardFailure = failure;
        }
      }
      return Result.success((
        skipped: skipped,
        standardFailure: standardFailure,
      ));
    });
    _edits = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Result<void>> setAppPaths(List<String> paths) =>
      _mutate((policy) => policy.withAppPaths(paths));

  /// [edit] gets the list as it stands when the change runs, so a change made
  /// during a dialog stays.
  Future<Result<void>> editAppPaths(
    List<String> Function(List<String> paths) edit,
  ) => _mutate((policy) => policy.withAppPaths(edit(policy.appPaths)));

  Future<Result<void>> editAppPackages(
    List<String> Function(List<String> packages) edit,
  ) => _mutate((policy) => policy.withAppPackages(edit(policy.appPackages)));

  Future<Result<void>> replaceAppPath(String path, String replacement) =>
      _mutate((policy) => policy.withAppPathReplaced(path, replacement));

  /// Blocked: no network at all while a session is up. Leaves the split list.
  Future<Result<void>> setBlockedApps(
    List<String> apps, {
    required bool onDesktop,
  }) => _mutateDevice(
    (policy) => onDesktop
        ? policy.withBlockedAppPaths(apps)
        : policy.withBlockedAppPackages(apps),
  );

  Future<Result<void>> editBlockedAppPackages(
    List<String> Function(List<String> packages) edit,
  ) => _mutateDevice(
    (policy) => policy.withBlockedAppPackages(edit(policy.blockedAppPackages)),
  );

  Future<Result<void>> editBlockedAppPaths(
    List<String> Function(List<String> paths) edit,
  ) => _mutateDevice(
    (policy) => policy.withBlockedAppPaths(edit(policy.blockedAppPaths)),
  );

  /// The list as a file holds it, with its app groups. [replace] drops the list
  /// there was and takes [mode]. [blocked] takes it as the blocked list, with
  /// the networks [blockedNetworks] keep its apps off.
  Future<Result<void>> takeAppList(
    List<String> apps, {
    required bool onDesktop,
    required List<AppGroup> groups,
    required Map<String, String> groupOf,
    required bool replace,
    required SettingsTarget target,
    AppsMode? mode,
    bool blocked = false,
    Map<String, AppBlockNetwork> blockedNetworks = const {},
  }) => _mutate((policy) {
    List<String> over(List<String> held) =>
        replace ? apps : {...held, ...apps}.toList();
    final taken = switch ((blocked, onDesktop)) {
      (false, true) => policy.withAppPaths(over(policy.appPaths)),
      (false, false) => policy.withAppPackages(over(policy.appPackages)),
      (true, true) => policy.withBlockedAppPaths(over(policy.blockedAppPaths)),
      (true, false) =>
        policy
            .withBlockedAppPackages(over(policy.blockedAppPackages))
            .withBlockedAppNetworksJoined(blockedNetworks),
    }.withAppGroupsJoined(groups, groupOf);
    return replace && !blocked ? taken.copyWith(appsMode: mode) : taken;
  }, target: blocked ? (profileId: null) : target);

  /// A null [network] keeps [package] off every network.
  Future<Result<void>> setBlockedAppNetwork(
    String package,
    AppBlockNetwork? network,
  ) =>
      _mutateDevice((policy) => policy.withBlockedAppNetwork(package, network));

  /// Lets blocked [app] through for [_blockedAppPauseLength], or blocks it
  /// again at once.
  Future<Result<void>> pauseBlockedApp(String app, {required bool paused}) {
    final now = DateTime.now();
    return _mutateDevice(
      (policy) => policy.withBlockedAppPaused(
        app,
        paused ? now.add(_blockedAppPauseLength) : null,
        now: now,
      ),
    );
  }

  Future<Result<void>> setNewAppsBlocked({required bool blocked}) =>
      _mutateDevice(
        (policy) =>
            policy.withNewAppsBlocked(blocked: blocked, now: DateTime.now()),
      );

  Future<Result<void>> setBlockedAppsNotify({required bool notify}) =>
      _mutateDevice((policy) => policy.copyWith(blockedAppsNotify: notify));

  /// The pauses the session gave from its notification while nothing here
  /// knew.
  Future<Result<void>> takeAppsLetThrough(Map<String, DateTime> given) =>
      _mutateDevice(
        (policy) =>
            policy.withBlockedAppsLetThrough(given, now: DateTime.now()),
      );

  /// [apps] as the device lists them now. The firmware's own never count.
  Future<Result<void>> takeNewApps(List<InstalledApp> apps) => _mutateDevice(
    (policy) => policy.withNewAppsTaken({
      for (final app in apps)
        if ((app.isSystem, app.firstInstalled) case (false, final installed?))
          app.packageName: installed,
    }),
  );

  Future<Result<void>> addAppGroup(String name) =>
      _mutate((policy) => policy.withAppGroup(AppGroup.named(name)));

  /// [into] may be a group made for the move. Null takes the apps out of
  /// theirs. An app put into a group is chosen too.
  Future<Result<MovedPlaces>> fileApps(
    Set<String> apps,
    AppGroup? into, {
    required bool onDesktop,
  }) => _taking(
    (policy) => policy.placesOf(apps: apps, onDesktop: onDesktop),
    (policy) => switch (into) {
      null => policy,
      final group =>
        policy.withAppGroup(group).withAppsChosen(apps, onDesktop: onDesktop),
    }.withAppsFiled(apps, into?.id),
  );

  Future<Result<MovedPlaces>> placeApps(
    List<String> apps,
    String beside, {
    required bool after,
    required bool onDesktop,
  }) => _taking(
    (policy) => policy.placesOf(apps: apps, onDesktop: onDesktop),
    (policy) =>
        policy.withAppsPlaced(apps, beside, after: after, onDesktop: onDesktop),
  );

  Future<Result<MovedPlaces>> placeAppGroup(
    String id,
    String beside, {
    required bool after,
  }) => _taking(
    (policy) => policy.placesOf(appGroups: [id]),
    (policy) => policy.withAppGroupPlaced(id, beside, after: after),
  );

  Future<Result<void>> renameAppGroup(AppGroup group, String name) =>
      _mutate((policy) => policy.withAppGroup(group.copyWith(name: name)));

  Future<Result<void>> setAppGroupIcon(String groupId, ChosenIcon icon) =>
      _mutate((policy) {
        final current = policy.appGroupById(groupId);
        return current == null
            ? policy
            : policy.withAppGroup(current.copyWith(icon: icon));
      });

  Future<Result<void>> toggleAppGroup(
    AppGroup group, {
    required bool enabled,
  }) => _mutate(
    (policy) => policy.withAppGroup(group.copyWith(enabled: enabled)),
  );

  /// The group is every profile's, so [withApps] its apps leave the lists of
  /// all of them and of their drafts, else they stay, ungrouped. The lists go
  /// first: an app of a group switched off never acts on the way.
  Future<Result<AppGroupRemoval>> removeAppGroup(
    AppGroup group, {
    required bool withApps,
  }) => _serial(() async {
    final before = state.value ?? await future;
    final members = before.appsOfGroup(group.id);
    final AppGroupRemoval removal = (
      group: (id: group.id, before: before),
      lists: {},
      drafts: {},
    );
    if (withApps && members.isNotEmpty) {
      if (await _readableProfiles() == null) {
        return const Result.failure(
          StorageFailure(StorageFailureReason.unreadable),
        );
      }
      final left = await _changeAppLists(
        (id, apps) {
          final kept = apps.without(members);
          if (!identical(kept, apps)) removal.lists[id] = apps;
          return kept;
        },
        (id, draft) {
          removal.drafts[id] = draft;
          return _draftWithout(draft, members);
        },
      );
      if (left case Failure(:final failure)) return Result.failure(failure);
    }
    final written = await _applyToStandard(
      (policy) => policy.withoutAppGroup(group.id, withApps: withApps),
    );
    if (written case Failure(:final failure)) {
      await _returnAppLists(removal.lists, removal.drafts, members);
      return Result.failure(failure);
    }
    return Result.success(removal);
  });

  /// The group goes first, or the apps of one switched off would act until it
  /// is back. An app blocked meanwhile stays off the lists.
  Future<Result<void>> putBackAppGroup(AppGroupRemoval removed) =>
      _serial(() async {
        final RemovedAppGroup(:id, :before) = removed.group;
        final now = state.value ?? await future;
        final written = await _applyToStandard(
          (policy) => policy.withAppGroupPutBack(removed.group),
          undoable: true,
        );
        if (written is Failure<void>) return written;
        return _putBackAppLists(
          removed.lists,
          removed.drafts,
          before.appsOfGroup(id).difference({
            ...now.blockedAppPackages,
            ...now.blockedAppPaths,
          }),
        );
      });

  /// After a refused write: the lists changed ahead of it stand as before.
  Future<void> _returnAppLists(
    Map<String, SessionApps> lists,
    Map<String, ProfileDraft> drafts,
    Set<String> apps,
  ) async {
    if (await _putBackAppLists(lists, drafts, apps) case Failure(
      :final failure,
    )) {
      _logger.failure('Apps did not return to the lists', failure);
    }
  }

  Future<Result<void>> _putBackAppLists(
    Map<String, SessionApps> lists,
    Map<String, ProfileDraft> drafts,
    Set<String> apps,
  ) async {
    if (lists.isEmpty && drafts.isEmpty) return const Result.success(null);
    SettingsProfile restored(SettingsProfile profile, SessionApps? before) =>
        before == null
        ? profile
        : _withAppsChanged(
            profile,
            (current) => current.withPutBack(apps, before: before),
          );
    return _changeAppLists(
      (id, current) => switch (lists[id]) {
        final before? => current.withPutBack(apps, before: before),
        null => current,
      },
      (id, draft) {
        final was = drafts[id];
        return ProfileDraft(
          base: restored(draft.base, was == null ? lists[id] : was.base.apps),
          edited: restored(
            draft.edited,
            was == null ? lists[id] : was.edited.apps,
          ),
        );
      },
    );
  }

  /// The app list of every profile that has its own, in one write, and then
  /// the drafts, which would take it for a change by another hand.
  Future<Result<void>> _changeAppLists(
    SessionApps Function(String id, SessionApps apps) change,
    ProfileDraft Function(String id, ProfileDraft draft) changeDraft,
  ) async {
    final written = await ref
        .read(settingsProfilesControllerProvider.notifier)
        .reviseProfiles((stored) {
          var revised = stored;
          for (final profile in stored.profiles) {
            final changed = _withAppsChanged(
              profile,
              (apps) => change(profile.id, apps),
            );
            if (!identical(changed, profile)) {
              revised = revised.withProfile(changed);
            }
          }
          return identical(revised, stored) ? null : revised;
        });
    if (written is Success<void>) {
      ref.read(profileDraftsProvider.notifier).follow(changeDraft);
    }
    return written;
  }

  static SettingsProfile _withAppsChanged(
    SettingsProfile profile,
    SessionApps Function(SessionApps apps) change,
  ) {
    final apps = profile.apps;
    if (apps == null) return profile;
    final changed = change(apps);
    return identical(changed, apps) ? profile : profile.copyWith(apps: changed);
  }

  Future<Result<void>> setAppsEnabled({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(appsEnabled: enabled));

  Future<Result<void>> setAppsMode(AppsMode mode) =>
      _mutate((policy) => policy.copyWith(appsMode: mode));

  Future<Result<void>> setStrictSplitTunnel({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(strictSplitTunnel: enabled));

  Future<Result<void>> setKillSwitch(KillSwitchMode mode) =>
      _mutate((policy) => policy.copyWith(killSwitch: mode));

  Future<Result<void>> setKillSwitchAndLocalNetwork(
    KillSwitchMode mode, {
    required bool localNetwork,
  }) async {
    assert(
      mode != KillSwitchMode.strict || !localNetwork,
      'the strict mode takes no local network bypass',
    );
    final modeBefore = (state.value ?? await future).killSwitch;
    return changeKillSwitchBesideLocalNetwork(
      localNetwork: localNetwork,
      localNetworkBefore: ref.read(localNetworkControllerProvider),
      changeMode: () => setKillSwitch(mode),
      restoreMode: () => setKillSwitch(modeBefore),
      setLocalNetwork: ref.read(localNetworkControllerProvider.notifier).set,
    );
  }

  Future<Result<void>> setPauseOpensNetwork({required bool opens}) =>
      _mutate((policy) => policy.copyWith(pauseOpensNetwork: opens));

  Future<Result<void>> setExhaustionOpensNetwork({required bool opens}) =>
      _mutate((policy) => policy.copyWith(exhaustionOpensNetwork: opens));

  Future<Result<void>> editAllowedDnsServers(
    List<String> Function(List<String> servers) edit,
  ) => _mutate(
    (policy) =>
        policy.copyWith(allowedDnsServers: edit(policy.allowedDnsServers)),
  );

  Future<Result<void>> setInvisibleOnLan({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(invisibleOnLan: enabled));

  /// What of [typed] was taken and what was refused, judged against the policy
  /// the write meets. [inTunnel] sends the networks through the VPN.
  Future<Result<TypedLocalNetworks>> addLocalNetworks(
    String typed, {
    required bool inTunnel,
  }) async {
    TypedLocalNetworks judge(TrafficPolicy policy) => takeTypedLocalNetworks(
      typed,
      inTunnel ? policy.localNetworksInTunnel : policy.extraLocalNetworks,
      inTunnel
          ? (text, held) => localNetworkInTunnelRefusal(
              text,
              policy.extraLocalNetworks,
              held,
            )
          : extraLocalNetworkRefusal,
    );
    final stored = await _taking(judge, (policy) {
      final taken = judge(policy).taken;
      return taken.isEmpty
          ? policy
          : _withLocalNetworks(
              policy,
              (networks) => [...networks, ...taken],
              inTunnel: inTunnel,
            );
    });
    return switch (stored) {
      Failure(:final failure) => Result.failure(failure),
      Success(:final value) => Result.success(value.taken),
    };
  }

  Future<Result<void>> editLocalNetworks(
    List<String> Function(List<String> networks) edit, {
    required bool inTunnel,
  }) =>
      _mutate((policy) => _withLocalNetworks(policy, edit, inTunnel: inTunnel));

  static TrafficPolicy _withLocalNetworks(
    TrafficPolicy policy,
    List<String> Function(List<String> networks) edit, {
    required bool inTunnel,
  }) => inTunnel
      ? policy.copyWith(
          localNetworksInTunnel: edit(policy.localNetworksInTunnel),
        )
      : policy.copyWith(extraLocalNetworks: edit(policy.extraLocalNetworks));

  Future<Result<void>> setLocalNetworksConnectedOnly({required bool only}) =>
      _mutate((policy) => policy.copyWith(localNetworksConnectedOnly: only));

  /// Succeeds with why the route was not taken, null once it is stored.
  Future<Result<LocalNetworkRefusal?>> addLocalNetworkRoute(
    String network,
    String gateway,
  ) async {
    LocalNetworkRefusal? refusal;
    final stored = await _mutate((policy) {
      final routes = policy.localNetworkRoutes;
      refusal = localNetworkRouteRefusal(network, gateway, routes);
      return refusal != null
          ? policy
          : policy.copyWith(
              localNetworkRoutes: [
                ...routes,
                ...acceptedLocalNetworkRoutes([
                  LocalNetworkRoute(network: network, gateway: gateway),
                ]),
              ],
            );
    });
    return switch (stored) {
      Failure(:final failure) => Result.failure(failure),
      Success() => Result.success(refusal),
    };
  }

  Future<Result<void>> editLocalNetworkRoutes(
    List<LocalNetworkRoute> Function(List<LocalNetworkRoute> routes) edit,
  ) => _mutate(
    (policy) =>
        policy.copyWith(localNetworkRoutes: edit(policy.localNetworkRoutes)),
  );

  Future<Result<void>> setResolvers({String? primary, String? secondary}) =>
      _mutate(
        (policy) => policy.copyWith(
          resolvers: (primary: primary, secondary: secondary),
        ),
      );

  Future<Result<void>> setUseAmneziaDns({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(useAmneziaDns: enabled));

  Future<Result<void>> setResolveBypassLocally({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(resolveBypassLocally: enabled));

  Future<Result<void>> setDnsTransport(DnsTransport transport) =>
      _mutate((policy) => policy.copyWith(dnsTransport: transport));

  Future<Result<void>> setSystemDns({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(systemDns: enabled));

  Future<Result<void>> setTunnelOnlyDns({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(tunnelOnlyDns: enabled));

  Future<Result<void>> setStunInTunnel({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(stunInTunnel: enabled));

  Future<Result<void>> setStalledToTunnel({required bool enabled}) =>
      _mutate((policy) => policy.copyWith(stalledToTunnel: enabled));

  /// [replaced] is the rule as it was before the edit.
  Future<Result<void>> saveResolverRule(
    ResolverRule rule, {
    ResolverRule? replaced,
    SettingsTarget? target,
  }) => _mutate(
    (policy) => policy.withResolverRule(rule, replaced: replaced),
    target: target,
  );

  /// Succeeds with the rule as it was stored, for [putBackResolverRule].
  Future<Result<Undoable<ResolverRule>>> removeResolverRule(
    ResolverRule rule,
  ) => _taking(
    (policy) => policy.resolverRules.firstWhere(
      (existing) => existing == rule,
      orElse: () => rule,
    ),
    (policy) => policy.withoutResolverRule(rule),
  );

  Future<Result<void>> putBackResolverRule(Undoable<ResolverRule> removed) =>
      _mutate(
        (policy) => policy.withResolverRule(removed.taken),
        target: removed.from,
      );

  Future<Result<void>> toggleResolverRule(
    ResolverRule rule, {
    required bool enabled,
  }) => _mutate(
    (policy) => policy.withResolverRule(rule.copyWith(enabled: enabled)),
  );

  /// [replaced] is the name the record had before the edit.
  Future<Result<void>> saveDnsRecord(DnsRecord record, {String? replaced}) =>
      _mutate((policy) => policy.withDnsRecord(record, replaced: replaced));

  /// In one write, each over the record its name has.
  Future<Result<void>> saveDnsRecords(List<DnsRecord> records) => _mutate(
    (policy) =>
        records.fold(policy, (policy, record) => policy.withDnsRecord(record)),
  );

  /// Succeeds with the record as it was stored, for [putBackDnsRecord].
  Future<Result<Undoable<DnsRecord>>> removeDnsRecord(DnsRecord record) =>
      _taking(
        (policy) => policy.dnsRecords.firstWhere(
          (existing) => existing.name == record.name,
          orElse: () => record,
        ),
        (policy) => policy.withoutDnsRecord(record.name),
      );

  Future<Result<void>> putBackDnsRecord(Undoable<DnsRecord> removed) => _mutate(
    (policy) => policy.withDnsRecord(removed.taken),
    target: removed.from,
  );

  /// The switch alone, a record edited meanwhile keeps its addresses.
  Future<Result<void>> toggleDnsRecord(String name, {required bool enabled}) =>
      _mutate(
        (policy) => policy.copyWith(
          dnsRecords: [
            for (final record in policy.dnsRecords)
              record.name == name ? record.copyWith(enabled: enabled) : record,
          ],
        ),
      );

  /// [change], with what [take] found before it, read from the same stored
  /// policy the change runs on.
  Future<Result<Undoable<T>>> _taking<T extends Object>(
    T Function(TrafficPolicy policy) take,
    TrafficPolicy Function(TrafficPolicy policy) change,
  ) async {
    final from = _editedNow();
    T? taken;
    final stored = await _mutate((policy) {
      taken = take(policy);
      return change(policy);
    }, target: from);
    return switch ((stored, taken)) {
      (Failure(:final failure), _) => Result.failure(failure),
      (_, final taken?) => Result.success((taken: taken, from: from)),
      (_, null) => throw StateError('a change stored without being run'),
    };
  }

  SettingsTarget _editedNow() => (profileId: ref.read(editedProfileIdProvider));

  /// [target] is what the screens edit at the call, not at the write. An edit
  /// [inForce] answers a question about the rules a session has now: it is
  /// stored over an open draft of the profile, and the draft takes it too.
  Future<Result<void>> _mutate(
    TrafficPolicy Function(TrafficPolicy policy) change, {
    SettingsTarget? target,
    bool inForce = false,
  }) {
    final into = target ?? _editedNow();
    return _serial(() => _apply(change, into, inForce: inForce));
  }

  /// For what only the device has, whatever profile the screens edit: judged by
  /// the standard lists, and not refused for a section the profile inherits.
  Future<Result<void>> _mutateDevice(
    TrafficPolicy Function(TrafficPolicy policy) change,
  ) => _mutate(change, target: (profileId: null));

  /// A fetched list reaches every copy of its category: the standard rules,
  /// each profile that holds rules of its own and each draft of one.
  Future<Result<void>> _mutateEverywhere(
    TrafficPolicy Function(TrafficPolicy policy) change,
  ) => _serial(() => _changeEverywhere(change));

  /// [_mutateEverywhere] while the policies are still [judged], null where one
  /// of them has changed since.
  Future<Result<void>?> _mutateJudged(
    _JudgedPolicies judged,
    TrafficPolicy Function(TrafficPolicy policy) change,
  ) => _serial(() async {
    final (:standard, :profiles) = await _policiesNow();
    return identical(standard, judged.standard) &&
            identical(profiles, judged.profiles)
        ? _changeEverywhere(change)
        : null;
  });

  Future<T> _serial<T>(Future<T> Function() task) {
    final result = _edits.then((_) => task());
    _edits = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Result<void>> _changeEverywhere(
    TrafficPolicy Function(TrafficPolicy policy) change,
  ) async {
    final standard = await _applyToStandard(change);
    if (standard is Failure<void>) return standard;
    SettingsProfile changeRules(SettingsProfile profile) {
      final rules = profile.rules;
      if (rules == null) return profile;
      final view = TrafficPolicy.of(session: SessionPolicy(rules: rules));
      final changed = change(view);
      return identical(changed, view)
          ? profile
          : profile.copyWith(rules: changed.session.rules);
    }

    ref.read(profileDraftsProvider.notifier).followStored(changeRules);
    final profiles = await _readableProfiles();
    for (final profile in [...?profiles?.profiles]) {
      if (profile.rules == null) continue;
      final written = await ref
          .read(settingsProfilesControllerProvider.notifier)
          .editProfile(profile.id, changeRules);
      // Deleted since the profiles were read: its copy went with it.
      if (written case Failure(:final failure)
          when failure != const ProfileFailure(ProfileFailureReason.gone)) {
        return written;
      }
    }
    return const Result<void>.success(null);
  }

  /// Null where the profiles cannot be read: what needs them waits for a later
  /// edit or fetch, and the standard settings are not held back.
  Future<SettingsProfiles?> _readableProfiles() async {
    try {
      final profiles = await ref.read(
        settingsProfilesControllerProvider.future,
      );
      return identical(profiles, unreadSettingsProfiles) ? null : profiles;
    } on Object catch (error) {
      _logger.warning('profiles not reached for a list', error);
      return null;
    }
  }

  /// The sections of a profile's own take the edit and the device part goes to
  /// the standard policy.
  Future<Result<void>> _apply(
    TrafficPolicy Function(TrafficPolicy policy) change,
    SettingsTarget target, {
    required bool inForce,
  }) => switch (target.profileId) {
    final id? => _applyToProfile(id, change, inForce: inForce),
    null => _applyToStandard(change),
  };

  Future<Result<void>> _applyToProfile(
    String id,
    TrafficPolicy Function(TrafficPolicy policy) change, {
    required bool inForce,
  }) async {
    final current = state.value ?? await future;
    DevicePolicy? device;
    Result<SettingsProfile> revise(SettingsProfile profile) {
      switch (reviseUnder(current, profile, change)) {
        case Failure(:final failure):
          return Result.failure(failure);
        case Success(value: null):
          return Result.success(profile);
        case Success(:final value?):
          device = value.device;
          return Result.success(value.profile);
      }
    }

    final drafts = ref.read(profileDraftsProvider.notifier);
    final written = inForce
        ? await ref
              .read(settingsProfilesControllerProvider.notifier)
              .reviseProfile(id, revise)
        : await drafts.revise(id, revise);
    if (written is Failure<void>) return written;
    if (inForce) {
      drafts.followStored(
        (profile) => profile.id != id
            ? profile
            : switch (reviseUnder(current, profile, change)) {
                Success(:final value?) => value.profile,
                _ => profile,
              },
      );
    }
    return _applyToStandard(
      (stored) => switch (device) {
        null => stored,
        final device => TrafficPolicy.of(
          device: device,
          session: stored.session,
        ),
      },
      tidies: true,
    );
  }

  /// The groups of [policy] without the apps no list holds, the profiles'
  /// and their drafts' among them. Left whole where those cannot be read.
  Future<TrafficPolicy> _withGroupsTidied(TrafficPolicy policy) async {
    if (identical(policy.withOnlyFiled(const {}), policy)) return policy;
    final profiles = await _readableProfiles();
    if (profiles == null) return policy;
    return policy.withOnlyFiled({
      for (final profile in [
        ...profiles.profiles,
        for (final draft in ref.read(profileDraftsProvider).values)
          draft.edited,
      ]) ...[...?profile.apps?.appPackages, ...?profile.apps?.appPaths],
    });
  }

  /// Waits for the stored policy while it loads, so the save never replaces it with an empty one.
  /// [undoable] leaves the groups for a way back that puts back the list alone, [tidies]
  /// looks them over though [change] changed nothing: a profile's list may have let an app go.
  Future<Result<void>> _applyToStandard(
    TrafficPolicy Function(TrafficPolicy policy) change, {
    bool undoable = false,
    bool tidies = false,
  }) async {
    final repository = await ref.read(trafficRepositoryProvider.future);
    final current = state.value ?? await future;
    final changed = change(current);
    if (identical(changed, current) && !tidies) {
      return const Result.success(null);
    }
    final updated = undoable ? changed : await _withGroupsTidied(changed);
    if (identical(updated, current)) return const Result.success(null);
    switch (await repository.save(updated)) {
      case Success():
        // A controller disposed meanwhile has no state to set.
        if (ref.mounted) state = AsyncData(updated);
        return const Result.success(null);
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }
}

/// Only a source whose own interval has run out is fetched.
const Duration ruleSourceSweepEvery = Duration(hours: 1);

/// Null where nothing ticks, so a widget test holds no hourly timer.
@Riverpod(keepAlive: true)
Duration? ruleSourceTick(Ref ref) => null;

/// Only the export for the original asks: it routes a name by these
/// addresses. A seam so tests need no network.
typedef HostResolver = Future<List<String>> Function(String host);

@Riverpod(keepAlive: true)
HostResolver hostResolver(Ref ref) => _lookupHost;

/// Both families: an unclassified IPv6 path is a way around the policy.
Future<List<String>> _lookupHost(String host) async {
  try {
    final found = await InternetAddress.lookup(
      host,
      type: InternetAddressType.any,
    ).timeout(const Duration(seconds: 3));
    return [for (final address in found) address.address];
  } on Exception {
    return const [];
  }
}

/// The names of [rules] to their addresses, a batch at a time: a list of a
/// thousand names asked one by one would take minutes.
Future<Map<String, List<String>>> resolveNames(
  Iterable<TrafficRule> rules,
  HostResolver resolve,
) async {
  final names = namesForOriginal(rules).toList();
  final resolved = <String, List<String>>{};
  for (var start = 0; start < names.length; start += resolveBatch) {
    final batch = names.skip(start).take(resolveBatch).toList();
    final answers = await Future.wait(batch.map(resolve));
    for (final (index, name) in batch.indexed) {
      // Copied before sorting: a resolver may hand back an unmodifiable view.
      resolved[name] = [...answers[index]]..sort(compareAddresses);
    }
  }
  return resolved;
}

const int resolveBatch = 32;

/// Synchronous: the config is built on the way into `start`. Off the desktop a
/// kill switch mode from a Windows backup reads as off.
@Riverpod(keepAlive: true)
TrafficPolicy standardTrafficPolicy(Ref ref) => policyInForce(
  ref.watch(trafficPolicyControllerProvider).value ?? TrafficPolicy.empty,
  onDesktop: ref.watch(onDesktopHostProvider),
);

/// The policy a session on the chosen server runs under, its profile in place.
@Riverpod(keepAlive: true)
TrafficPolicy activeTrafficPolicy(Ref ref) => policyUnder(
  ref.watch(standardTrafficPolicyProvider),
  ref.watch(activeSettingsProfileProvider),
);

/// Whether the stored settings a session is built from were read, or failed to
/// be: until then the standard ones or empty ones stand in.
@Riverpod(keepAlive: true)
bool sessionSettingsRead(Ref ref) {
  bool answered(AsyncValue<Object?> read) => read.hasValue || read.hasError;
  if (!answered(ref.watch(trafficPolicyControllerProvider)) ||
      !answered(ref.watch(proxyProfileControllerProvider)) ||
      !answered(ref.watch(networkRulesControllerProvider))) {
    return false;
  }
  if (ref.watch(resolverSetsProvider).isLoading) return false;
  if (!ref.watch(profilesEnabledControllerProvider)) return true;
  return answered(ref.watch(settingsProfilesControllerProvider));
}

/// [activeTrafficPolicy] for a server that need not be the chosen one.
@riverpod
TrafficPolicy serverTrafficPolicy(Ref ref, String serverId) => policyUnder(
  ref.watch(standardTrafficPolicyProvider),
  ref.watch(serverSettingsProfileProvider(serverId)),
);

/// What the settings screens show and change: the standard policy, or the
/// profile being edited over it. Null while the policy loads.
@Riverpod(keepAlive: true)
TrafficPolicy? editedTrafficPolicy(Ref ref) {
  final profileId = ref.watch(editedProfileIdProvider);
  return ref.watch(targetTrafficPolicyProvider((profileId: profileId)));
}

/// The policy an edit meant for [target] meets. A profile that is gone reads
/// as the standard settings, and the edit itself is refused.
@Riverpod(keepAlive: true)
TrafficPolicy? targetTrafficPolicy(Ref ref, SettingsTarget target) {
  final stored = ref.watch(trafficPolicyControllerProvider).value;
  if (stored == null) return null;
  final profile = switch (target.profileId) {
    final id? => ref.watch(profileUnderEditProvider(id)),
    null => null,
  };
  return profile == null ? stored : profileView(stored, profile);
}

/// [editedTrafficPolicy] with what its resolver rules send past the tunnel, for
/// a screen that says where a name goes.
@Riverpod(keepAlive: true)
TrafficPolicy? decidingTrafficPolicy(Ref ref) {
  final policy = ref.watch(editedTrafficPolicyProvider);
  if (policy == null) return null;
  return withActingResolverDirections(
    policy,
    protocol: ref.watch(activeProtocolProvider),
    onDesktop: ref.watch(onDesktopHostProvider),
    routesNames: ref.watch(nameRoutingProvider),
  );
}

/// What the resolver rules being edited send past the tunnel of their own.
@Riverpod(keepAlive: true)
List<TrafficRule> actingResolverDirections(Ref ref) {
  final edited = ref.watch(editedTrafficPolicyProvider);
  final deciding = ref.watch(decidingTrafficPolicyProvider);
  return edited == null || identical(edited, deciding)
      ? const []
      : edited.resolverDirections;
}

/// [policy] as a session reads it here, whether stored or still a draft.
TrafficPolicy policyInForce(TrafficPolicy policy, {required bool onDesktop}) =>
    onDesktop ? policy : policy.copyWith(killSwitch: KillSwitchMode.off);

/// The including list the kill switch holds alone, kept alive like the setting
/// that reads it. The driver's status is a call to the service, so it is asked
/// only while there is a list. Null until the settings and the driver answer.
@Riverpod(keepAlive: true)
List<String>? killSwitchChosenApps(Ref ref) {
  if (!ref.watch(sessionSettingsReadProvider)) return null;
  final policy = ref.watch(activeTrafficPolicyProvider);
  if (!policy.appsOnlyListed(onDesktop: true)) return const [];
  final driver = ref.watch(splitDriverControllerProvider);
  if (!driver.hasValue && !driver.hasError) return null;
  final ready = driver.value?.ready ?? false;
  return programsDecide(policy, onDesktop: true, appEngineReady: ready)
      ? policy.appsFor(onDesktop: true)
      : const [];
}
