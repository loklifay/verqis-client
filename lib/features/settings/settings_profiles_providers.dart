import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../app/theme/theme_providers.dart';
import '../../data/settings/cached_preference_reader.dart';
import '../../data/settings/preference_keys.dart';
import '../../data/settings/preference_writes.dart';
import '../../data/settings/profile_draft.dart';
import '../../data/settings/session_preferences.dart';
import '../../data/settings/settings_profiles_repository.dart';
import '../../data/storage/storage_providers.dart';
import '../../data/traffic/profile_policy.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/session_policy.dart';
import '../home/connection_providers.dart';
import '../servers/servers_providers.dart';
import 'settings_providers.dart';

part 'settings_profiles_providers.g.dart';

const AppLogger _logger = AppLogger('profiles');

/// Empty, and told apart from a stored empty document by identity: a store
/// that did not read is neither written over nor taken for the standard
/// settings.
final SettingsProfiles unreadSettingsProfiles = SettingsProfiles();

@Riverpod(keepAlive: true)
class SettingsProfilesController extends _$SettingsProfilesController {
  /// One change at a time, or two begun together would start from the same
  /// document and the later would drop the earlier.
  Future<void> _edits = Future<void>.value();

  @override
  Future<SettingsProfiles> build() async {
    final repository = await ref.watch(
      settingsProfilesRepositoryProvider.future,
    );
    switch (await repository.load()) {
      case Success(:final value):
        return _leavingVanished(value, repository);
      case Failure(:final failure):
        _logger.warning('profiles unread', failure);
        return unreadSettingsProfiles;
    }
  }

  /// The screens stop editing a profile the document no longer holds. Looked
  /// for twice, as one created during the first reading is in the second.
  Future<SettingsProfiles> _leavingVanished(
    SettingsProfiles read,
    SettingsProfilesRepository repository,
  ) async {
    if (!ref.mounted) return read;
    final edited = ref.read(editedProfileIdProvider);
    if (edited == null || read.byId(edited) != null) return read;
    switch (await repository.load()) {
      case Success(value: final again):
        if (ref.mounted &&
            again.byId(edited) == null &&
            ref.read(editedProfileIdProvider) == edited) {
          ref.read(editedProfileIdProvider.notifier).edit(null);
        }
        return again;
      case Failure():
        return read;
    }
  }

  Future<Result<SettingsProfile>> create(
    String name, {
    ChosenIcon? icon,
  }) async {
    final profile = SettingsProfile.named(name, icon: icon);
    return switch (await _update((profiles) => profiles.withProfile(profile))) {
      Success() => Result.success(profile),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  Future<Result<void>> rename(String id, String name) =>
      editProfile(id, (profile) => profile.copyWith(name: name));

  Future<Result<void>> setIcon(String id, ChosenIcon? icon) =>
      editProfile(id, (profile) => profile.copyWith(chosenIcon: (icon: icon)));

  /// The screens stop editing it first, or the next edit would have nowhere
  /// to go.
  Future<Result<void>> delete(String id) {
    if (ref.read(editedProfileIdProvider) == id) {
      ref.read(editedProfileIdProvider.notifier).edit(null);
    }
    return _update((profiles) => profiles.without(id));
  }

  Future<Result<void>> assignServer(String serverId, String? profileId) =>
      _update((profiles) => profiles.withServer(serverId, profileId));

  Future<Result<void>> assignGroup(String groupId, String? profileId) =>
      _update((profiles) => profiles.withGroup(groupId, profileId));

  Future<Result<void>> editProfile(
    String id,
    SettingsProfile Function(SettingsProfile profile) change,
  ) => reviseProfile(id, (profile) => Result.success(change(profile)));

  /// [change] meets the profile as stored now and may refuse it. A profile gone
  /// meanwhile is refused as well.
  Future<Result<void>> reviseProfile(
    String id,
    Result<SettingsProfile> Function(SettingsProfile profile) change,
  ) async {
    AppFailure? refused;
    final stored = await _update((profiles) {
      final profile = profiles.byId(id);
      if (profile == null) {
        refused = const ProfileFailure(ProfileFailureReason.gone);
        return null;
      }
      switch (change(profile)) {
        case Success(value: final changed):
          return identical(changed, profile)
              ? null
              : profiles.withProfile(changed);
        case Failure(:final failure):
          refused = failure;
          return null;
      }
    });
    return switch (refused) {
      final failure? => Result.failure(failure),
      null => stored,
    };
  }

  /// Several profiles in one write: [change] meets them as stored now, and null
  /// writes nothing.
  Future<Result<void>> reviseProfiles(
    SettingsProfiles? Function(SettingsProfiles profiles) change,
  ) => _update(change);

  Future<Result<void>> _update(
    SettingsProfiles? Function(SettingsProfiles profiles) change,
  ) {
    final result = _edits.then((_) => _apply(change));
    _edits = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Result<void>> _apply(
    SettingsProfiles? Function(SettingsProfiles profiles) change,
  ) async {
    final current = state.value ?? await future;
    if (identical(current, unreadSettingsProfiles)) {
      return const Result.failure(
        StorageFailure(StorageFailureReason.unreadable),
      );
    }
    final repository = await ref.read(
      settingsProfilesRepositoryProvider.future,
    );
    switch (await repository.update(change)) {
      case Success(:final value):
        if (ref.mounted) state = AsyncData(value);
        return const Result.success(null);
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }
}

/// Kept, not deleted, while off: the profiles come back as they were.
@Riverpod(keepAlive: true)
class ProfilesEnabledController extends _$ProfilesEnabledController {
  /// One write at a time, so the disk ends on the last choice.
  Future<void> _writes = Future<void>.value();

  @override
  bool build() => storedProfilesEnabled(
    CachedPreferenceReader(ref.watch(sharedPreferencesProvider)),
  );

  /// Off, the screens go back to the standard settings. A choice the disk
  /// refused changes nothing: the next start and the console read the disk.
  Future<Result<void>> set({required bool enabled}) {
    final result = _writes.then((_) => _set(enabled));
    _writes = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Result<void>> _set(bool enabled) async {
    if (state == enabled) return const Result.success(null);
    final kept = await ref
        .read(sharedPreferencesProvider)
        .keepBool(profilesEnabledKey, enabled);
    if (!kept) {
      return const Result.failure(
        StorageFailure(StorageFailureReason.writeFailed),
      );
    }
    if (!ref.mounted) return const Result.success(null);
    state = enabled;
    if (!enabled) ref.read(editedProfileIdProvider.notifier).edit(null);
    return const Result.success(null);
  }
}

/// The profiles a session is raised under, none while they are off.
@Riverpod(keepAlive: true)
Result<SettingsProfiles> sessionProfiles(Ref ref) {
  if (!ref.watch(profilesEnabledControllerProvider)) {
    return const Result.success(SettingsProfiles.empty);
  }
  final read = ref.watch(settingsProfilesControllerProvider);
  return switch (read.value) {
    final profiles? when !identical(profiles, unreadSettingsProfiles) =>
      Result.success(profiles),
    null when !read.hasError => const Result.failure(
      ConfigFailure(ConfigFailureReason.settingsReading),
    ),
    _ => const Result.failure(StorageFailure(StorageFailureReason.unreadable)),
  };
}

/// Which profile the settings screens edit, null for the standard settings.
/// Not stored: the settings open on the standard ones. Set only while the
/// profiles are on, so the policy's writes need not ask.
@Riverpod(keepAlive: true)
class EditedProfileId extends _$EditedProfileId {
  @override
  String? build() => null;

  void edit(String? id) {
    if (id != null && !ref.read(profilesEnabledControllerProvider)) return;
    state = id;
  }
}

/// The settings an edit is for, null for the standard ones. Taken when the edit
/// is made: the screens may turn to another profile before it is written.
typedef SettingsTarget = ({String? profileId});

/// The drafts by profile id, in memory only: they go with the app. While a
/// profile has one, every edit of its sections lands there instead of the
/// store, whichever screen makes it.
@Riverpod(keepAlive: true)
class ProfileDrafts extends _$ProfileDrafts {
  @override
  Map<String, ProfileDraft> build() => const {};

  SettingsProfile? _stored(String id) =>
      ref.read(settingsProfilesControllerProvider).value?.byId(id);

  void begin(String id) {
    final stored = _stored(id);
    if (stored == null || state.containsKey(id)) return;
    _put(id, ProfileDraft.of(stored));
  }

  void discard(String id) => _put(id, null);

  void _put(String id, ProfileDraft? draft) => state = {
    for (final entry in state.entries)
      if (entry.key != id) entry.key: entry.value,
    id: ?draft,
  };

  /// An edit of the profile's sections, into its draft where one is open and
  /// stored otherwise. [change] meets the profile as it stands there.
  Future<Result<void>> revise(
    String id,
    Result<SettingsProfile> Function(SettingsProfile profile) change,
  ) async {
    final draft = state[id];
    if (draft == null) {
      return ref
          .read(settingsProfilesControllerProvider.notifier)
          .reviseProfile(id, change);
    }
    final stored = _stored(id);
    if (stored == null) {
      return const Result.failure(ProfileFailure(ProfileFailureReason.gone));
    }
    final current = draft.over(stored);
    switch (change(current.edited)) {
      case Success(:final value):
        _put(id, current.revised(value));
        return const Result.success(null);
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }

  /// Made its own, the section starts as [standard] holds it now.
  Future<Result<void>> setSectionOwned(
    String id,
    ProfileSection section, {
    required bool own,
    required SessionPolicy standard,
    required SessionNetwork standardNetwork,
  }) => revise(
    id,
    (profile) => Result.success(
      profile.withSection(
        section,
        own: own,
        standard: standard,
        standardNetwork: standardNetwork,
      ),
    ),
  );

  /// What the app itself stored in every profile, such as a list it fetched,
  /// goes under the edits too, or each would read as a change by another hand.
  void followStored(SettingsProfile Function(SettingsProfile profile) change) =>
      follow(
        (_, draft) => ProfileDraft(
          base: change(draft.base),
          edited: change(draft.edited),
        ),
      );

  /// [followStored] where each half of a draft takes a change of its own.
  void follow(ProfileDraft Function(String id, ProfileDraft draft) change) =>
      state = {
        for (final MapEntry(key: id, value: draft) in state.entries)
          id: change(id, draft),
      };

  void settle(String id, ProfileSection section, {required bool keepDraft}) {
    final draft = state[id];
    final stored = _stored(id);
    if (draft == null || stored == null) return;
    _put(id, draft.settled(section, stored, keepDraft: keepDraft));
  }

  /// Reads the profile again and refuses when the draft no longer fits it.
  Future<Result<void>> check(String id) =>
      _write(id, state[id], (stored, _) => stored);

  /// Every edited section of [taken], the draft as it stands by default, in one
  /// write. Edits made since stay in the draft.
  Future<Result<void>> store(String id, {ProfileDraft? taken}) async {
    final storing = taken ?? state[id];
    final written = await _write(
      id,
      storing,
      (stored, draft) => stored.withSectionsOf(draft.edited, draft.touched),
    );
    if (written is Failure<void> || !ref.mounted) return written;
    final stored = _stored(id);
    final left = stored == null
        ? null
        : {...?storing?.touched}
              .fold(
                state[id],
                (draft, section) =>
                    draft?.settled(section, stored, keepDraft: true),
              )
              ?.over(stored);
    _put(id, left == null || left.isEmpty ? null : left);
    return written;
  }

  Future<Result<void>> _write(
    String id,
    ProfileDraft? written,
    SettingsProfile Function(SettingsProfile stored, ProfileDraft draft) change,
  ) => ref.read(settingsProfilesControllerProvider.notifier).reviseProfile(id, (
    stored,
  ) {
    final draft = written?.over(stored);
    if (draft == null) return Result.success(stored);
    return draft.conflictsWith(stored).isEmpty
        ? Result.success(change(stored, draft))
        : const Result.failure(
            ProfileFailure(ProfileFailureReason.changedMeanwhile),
          );
  });
}

typedef ProfileDraftView = ({SettingsProfile stored, ProfileDraft draft});

/// The draft of profile [id] over the profile as stored now. Null without one,
/// and while the profile is gone or unread.
@Riverpod(keepAlive: true)
ProfileDraftView? profileDraft(Ref ref, String id) {
  final draft = ref.watch(profileDraftsProvider)[id];
  if (draft == null) return null;
  final stored = ref.watch(settingsProfilesControllerProvider).value?.byId(id);
  return stored == null ? null : (stored: stored, draft: draft.over(stored));
}

/// The profiles whose drafts hold edits not applied, which closing the app
/// would lose.
@Riverpod(keepAlive: true)
List<SettingsProfile> unappliedDrafts(Ref ref) => [
  for (final id in ref.watch(profileDraftsProvider).keys)
    if (ref.watch(profileDraftProvider(id)) case (:final stored, :final draft)?
        when !draft.isEmpty)
      stored,
];

/// Profile [id] as the settings screens edit it: its draft, else the stored
/// one. Null once it is gone.
@Riverpod(keepAlive: true)
SettingsProfile? profileUnderEdit(Ref ref, String id) =>
    ref.watch(profileDraftProvider(id))?.draft.edited ??
    ref.watch(settingsProfilesControllerProvider).value?.byId(id);

/// Null while the standard settings are edited.
@Riverpod(keepAlive: true)
SettingsProfile? editedSettingsProfile(Ref ref) =>
    switch (ref.watch(editedProfileIdProvider)) {
      final id? => ref.watch(profileUnderEditProvider(id)),
      null => null,
    };

/// The profile a session on [serverId] runs under, null for the standard
/// settings.
@riverpod
SettingsProfile? serverSettingsProfile(Ref ref, String serverId) =>
    switch (ref.watch(serverByIdProvider(serverId))) {
      final server? => _profileOf(ref, server),
      null => null,
    };

/// The profile of the session on the chosen server. One a fallback chain led
/// there keeps that of the server it set out from.
@Riverpod(keepAlive: true)
SettingsProfile? activeSettingsProfile(Ref ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  return _profileOf(ref, ref.watch(sessionAnchorProvider) ?? server);
}

/// The server whose settings the session keeps where they differ from those of
/// the server it stands on.
@Riverpod(keepAlive: true)
Server? foreignSettingsOwner(Ref ref) {
  final server = ref.watch(activeServerProvider);
  final anchor = ref.watch(sessionAnchorProvider);
  if (server == null || anchor == null) return null;
  return _profileOf(ref, anchor)?.id == _profileOf(ref, server)?.id
      ? null
      : anchor;
}

SettingsProfile? _profileOf(Ref ref, Server server) =>
    ref.watch(profilesEnabledControllerProvider)
    ? sessionProfile(
        ref.watch(settingsProfilesControllerProvider).value ??
            SettingsProfiles.empty,
        ref.watch(serversControllerProvider).value?.catalog ??
            ServerCatalog.empty,
        server,
      )
    : null;

@Riverpod(keepAlive: true)
SessionNetwork standardSessionNetwork(Ref ref) => SessionNetwork(
  ipv6: ref.watch(ipv6ModeControllerProvider),
  mtu: ref.watch(mtuControllerProvider),
);

/// What the chosen server's session asks of the network, its profile in place.
@Riverpod(keepAlive: true)
SessionNetwork activeSessionNetwork(Ref ref) {
  final standard = ref.watch(standardSessionNetworkProvider);
  return ref.watch(activeSettingsProfileProvider)?.overNetwork(standard) ??
      standard;
}

/// The network section as the settings screens show and change it.
@Riverpod(keepAlive: true)
class EditedSessionNetwork extends _$EditedSessionNetwork {
  @override
  SessionNetwork build() {
    final standard = ref.watch(standardSessionNetworkProvider);
    return ref.watch(editedSettingsProfileProvider)?.overNetwork(standard) ??
        standard;
  }

  Future<Result<void>> setIpv6(Ipv6Mode mode) => _edit(
    (network) => SessionNetwork(ipv6: mode, mtu: network.mtu),
    standard: () => ref.read(ipv6ModeControllerProvider.notifier).select(mode),
  );

  Future<Result<void>> setMtu(int? mtu) => _edit(
    (network) => SessionNetwork(ipv6: network.ipv6, mtu: mtu),
    standard: () => ref.read(mtuControllerProvider.notifier).set(mtu),
  );

  Future<Result<void>> _edit(
    SessionNetwork Function(SessionNetwork network) change, {
    required Future<void> Function() standard,
  }) async {
    final id = ref.read(editedProfileIdProvider);
    if (id == null) {
      await standard();
      return const Result.success(null);
    }
    return ref
        .read(profileDraftsProvider.notifier)
        .revise(
          id,
          (stored) => switch (stored.network) {
            final network? => Result.success(
              stored.copyWith(network: change(network)),
            ),
            null => const Result.failure(
              ProfileFailure(ProfileFailureReason.sectionInherited),
            ),
          },
        );
  }
}
