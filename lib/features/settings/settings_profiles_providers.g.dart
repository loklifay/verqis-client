// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'settings_profiles_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(SettingsProfilesController)
final settingsProfilesControllerProvider =
    SettingsProfilesControllerProvider._();

final class SettingsProfilesControllerProvider
    extends
        $AsyncNotifierProvider<SettingsProfilesController, SettingsProfiles> {
  SettingsProfilesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'settingsProfilesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$settingsProfilesControllerHash();

  @$internal
  @override
  SettingsProfilesController create() => SettingsProfilesController();
}

String _$settingsProfilesControllerHash() =>
    r'c296d04e4271dfac136f51cc2daa1ec120a41c39';

abstract class _$SettingsProfilesController
    extends $AsyncNotifier<SettingsProfiles> {
  FutureOr<SettingsProfiles> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<SettingsProfiles>, SettingsProfiles>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<SettingsProfiles>, SettingsProfiles>,
              AsyncValue<SettingsProfiles>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Kept, not deleted, while off: the profiles come back as they were.

@ProviderFor(ProfilesEnabledController)
final profilesEnabledControllerProvider = ProfilesEnabledControllerProvider._();

/// Kept, not deleted, while off: the profiles come back as they were.
final class ProfilesEnabledControllerProvider
    extends $NotifierProvider<ProfilesEnabledController, bool> {
  /// Kept, not deleted, while off: the profiles come back as they were.
  ProfilesEnabledControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'profilesEnabledControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$profilesEnabledControllerHash();

  @$internal
  @override
  ProfilesEnabledController create() => ProfilesEnabledController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$profilesEnabledControllerHash() =>
    r'aa01b33e0095e068fe2d751a057edd2308a4b2a8';

/// Kept, not deleted, while off: the profiles come back as they were.

abstract class _$ProfilesEnabledController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The profiles a session is raised under, none while they are off.

@ProviderFor(sessionProfiles)
final sessionProfilesProvider = SessionProfilesProvider._();

/// The profiles a session is raised under, none while they are off.

final class SessionProfilesProvider
    extends
        $FunctionalProvider<
          Result<SettingsProfiles>,
          Result<SettingsProfiles>,
          Result<SettingsProfiles>
        >
    with $Provider<Result<SettingsProfiles>> {
  /// The profiles a session is raised under, none while they are off.
  SessionProfilesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionProfilesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionProfilesHash();

  @$internal
  @override
  $ProviderElement<Result<SettingsProfiles>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Result<SettingsProfiles> create(Ref ref) {
    return sessionProfiles(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Result<SettingsProfiles> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Result<SettingsProfiles>>(value),
    );
  }
}

String _$sessionProfilesHash() => r'11f8452058f4596483fbc0c83c194aa5f89efb91';

/// Which profile the settings screens edit, null for the standard settings.
/// Not stored: the settings open on the standard ones. Set only while the
/// profiles are on, so the policy's writes need not ask.

@ProviderFor(EditedProfileId)
final editedProfileIdProvider = EditedProfileIdProvider._();

/// Which profile the settings screens edit, null for the standard settings.
/// Not stored: the settings open on the standard ones. Set only while the
/// profiles are on, so the policy's writes need not ask.
final class EditedProfileIdProvider
    extends $NotifierProvider<EditedProfileId, String?> {
  /// Which profile the settings screens edit, null for the standard settings.
  /// Not stored: the settings open on the standard ones. Set only while the
  /// profiles are on, so the policy's writes need not ask.
  EditedProfileIdProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'editedProfileIdProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$editedProfileIdHash();

  @$internal
  @override
  EditedProfileId create() => EditedProfileId();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$editedProfileIdHash() => r'88c4feb96c7430a4f54ad40e9cf01831de57025a';

/// Which profile the settings screens edit, null for the standard settings.
/// Not stored: the settings open on the standard ones. Set only while the
/// profiles are on, so the policy's writes need not ask.

abstract class _$EditedProfileId extends $Notifier<String?> {
  String? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String?, String?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String?, String?>,
              String?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The drafts by profile id, in memory only: they go with the app. While a
/// profile has one, every edit of its sections lands there instead of the
/// store, whichever screen makes it.

@ProviderFor(ProfileDrafts)
final profileDraftsProvider = ProfileDraftsProvider._();

/// The drafts by profile id, in memory only: they go with the app. While a
/// profile has one, every edit of its sections lands there instead of the
/// store, whichever screen makes it.
final class ProfileDraftsProvider
    extends $NotifierProvider<ProfileDrafts, Map<String, ProfileDraft>> {
  /// The drafts by profile id, in memory only: they go with the app. While a
  /// profile has one, every edit of its sections lands there instead of the
  /// store, whichever screen makes it.
  ProfileDraftsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'profileDraftsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$profileDraftsHash();

  @$internal
  @override
  ProfileDrafts create() => ProfileDrafts();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, ProfileDraft> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, ProfileDraft>>(value),
    );
  }
}

String _$profileDraftsHash() => r'f3437feb99cc10c004072f96dea3f55f6b5066bd';

/// The drafts by profile id, in memory only: they go with the app. While a
/// profile has one, every edit of its sections lands there instead of the
/// store, whichever screen makes it.

abstract class _$ProfileDrafts extends $Notifier<Map<String, ProfileDraft>> {
  Map<String, ProfileDraft> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<Map<String, ProfileDraft>, Map<String, ProfileDraft>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, ProfileDraft>, Map<String, ProfileDraft>>,
              Map<String, ProfileDraft>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The draft of profile [id] over the profile as stored now. Null without one,
/// and while the profile is gone or unread.

@ProviderFor(profileDraft)
final profileDraftProvider = ProfileDraftFamily._();

/// The draft of profile [id] over the profile as stored now. Null without one,
/// and while the profile is gone or unread.

final class ProfileDraftProvider
    extends
        $FunctionalProvider<
          ProfileDraftView?,
          ProfileDraftView?,
          ProfileDraftView?
        >
    with $Provider<ProfileDraftView?> {
  /// The draft of profile [id] over the profile as stored now. Null without one,
  /// and while the profile is gone or unread.
  ProfileDraftProvider._({
    required ProfileDraftFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'profileDraftProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileDraftHash();

  @override
  String toString() {
    return r'profileDraftProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<ProfileDraftView?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ProfileDraftView? create(Ref ref) {
    final argument = this.argument as String;
    return profileDraft(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProfileDraftView? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProfileDraftView?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ProfileDraftProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileDraftHash() => r'8c8e721871e55390b6afe0cb4c93f2b4054311ff';

/// The draft of profile [id] over the profile as stored now. Null without one,
/// and while the profile is gone or unread.

final class ProfileDraftFamily extends $Family
    with $FunctionalFamilyOverride<ProfileDraftView?, String> {
  ProfileDraftFamily._()
    : super(
        retry: null,
        name: r'profileDraftProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// The draft of profile [id] over the profile as stored now. Null without one,
  /// and while the profile is gone or unread.

  ProfileDraftProvider call(String id) =>
      ProfileDraftProvider._(argument: id, from: this);

  @override
  String toString() => r'profileDraftProvider';
}

/// The profiles whose drafts hold edits not applied, which closing the app
/// would lose.

@ProviderFor(unappliedDrafts)
final unappliedDraftsProvider = UnappliedDraftsProvider._();

/// The profiles whose drafts hold edits not applied, which closing the app
/// would lose.

final class UnappliedDraftsProvider
    extends
        $FunctionalProvider<
          List<SettingsProfile>,
          List<SettingsProfile>,
          List<SettingsProfile>
        >
    with $Provider<List<SettingsProfile>> {
  /// The profiles whose drafts hold edits not applied, which closing the app
  /// would lose.
  UnappliedDraftsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'unappliedDraftsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$unappliedDraftsHash();

  @$internal
  @override
  $ProviderElement<List<SettingsProfile>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  List<SettingsProfile> create(Ref ref) {
    return unappliedDrafts(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<SettingsProfile> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<SettingsProfile>>(value),
    );
  }
}

String _$unappliedDraftsHash() => r'f19ea519f6789ddb2b91a34f1d6da9add405ef65';

/// Profile [id] as the settings screens edit it: its draft, else the stored
/// one. Null once it is gone.

@ProviderFor(profileUnderEdit)
final profileUnderEditProvider = ProfileUnderEditFamily._();

/// Profile [id] as the settings screens edit it: its draft, else the stored
/// one. Null once it is gone.

final class ProfileUnderEditProvider
    extends
        $FunctionalProvider<
          SettingsProfile?,
          SettingsProfile?,
          SettingsProfile?
        >
    with $Provider<SettingsProfile?> {
  /// Profile [id] as the settings screens edit it: its draft, else the stored
  /// one. Null once it is gone.
  ProfileUnderEditProvider._({
    required ProfileUnderEditFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'profileUnderEditProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileUnderEditHash();

  @override
  String toString() {
    return r'profileUnderEditProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<SettingsProfile?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SettingsProfile? create(Ref ref) {
    final argument = this.argument as String;
    return profileUnderEdit(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SettingsProfile? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SettingsProfile?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ProfileUnderEditProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileUnderEditHash() => r'24a50c36717e881080b294263ff4a6ff6218c194';

/// Profile [id] as the settings screens edit it: its draft, else the stored
/// one. Null once it is gone.

final class ProfileUnderEditFamily extends $Family
    with $FunctionalFamilyOverride<SettingsProfile?, String> {
  ProfileUnderEditFamily._()
    : super(
        retry: null,
        name: r'profileUnderEditProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// Profile [id] as the settings screens edit it: its draft, else the stored
  /// one. Null once it is gone.

  ProfileUnderEditProvider call(String id) =>
      ProfileUnderEditProvider._(argument: id, from: this);

  @override
  String toString() => r'profileUnderEditProvider';
}

/// Null while the standard settings are edited.

@ProviderFor(editedSettingsProfile)
final editedSettingsProfileProvider = EditedSettingsProfileProvider._();

/// Null while the standard settings are edited.

final class EditedSettingsProfileProvider
    extends
        $FunctionalProvider<
          SettingsProfile?,
          SettingsProfile?,
          SettingsProfile?
        >
    with $Provider<SettingsProfile?> {
  /// Null while the standard settings are edited.
  EditedSettingsProfileProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'editedSettingsProfileProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$editedSettingsProfileHash();

  @$internal
  @override
  $ProviderElement<SettingsProfile?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SettingsProfile? create(Ref ref) {
    return editedSettingsProfile(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SettingsProfile? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SettingsProfile?>(value),
    );
  }
}

String _$editedSettingsProfileHash() =>
    r'e8a70b8c4f30192b67263cc81968320531e90f2d';

/// The profile a session on [serverId] runs under, null for the standard
/// settings.

@ProviderFor(serverSettingsProfile)
final serverSettingsProfileProvider = ServerSettingsProfileFamily._();

/// The profile a session on [serverId] runs under, null for the standard
/// settings.

final class ServerSettingsProfileProvider
    extends
        $FunctionalProvider<
          SettingsProfile?,
          SettingsProfile?,
          SettingsProfile?
        >
    with $Provider<SettingsProfile?> {
  /// The profile a session on [serverId] runs under, null for the standard
  /// settings.
  ServerSettingsProfileProvider._({
    required ServerSettingsProfileFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'serverSettingsProfileProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$serverSettingsProfileHash();

  @override
  String toString() {
    return r'serverSettingsProfileProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<SettingsProfile?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SettingsProfile? create(Ref ref) {
    final argument = this.argument as String;
    return serverSettingsProfile(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SettingsProfile? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SettingsProfile?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ServerSettingsProfileProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$serverSettingsProfileHash() =>
    r'77ed4bd5c808f28131ad8c0f0e9481f7173e4ec4';

/// The profile a session on [serverId] runs under, null for the standard
/// settings.

final class ServerSettingsProfileFamily extends $Family
    with $FunctionalFamilyOverride<SettingsProfile?, String> {
  ServerSettingsProfileFamily._()
    : super(
        retry: null,
        name: r'serverSettingsProfileProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The profile a session on [serverId] runs under, null for the standard
  /// settings.

  ServerSettingsProfileProvider call(String serverId) =>
      ServerSettingsProfileProvider._(argument: serverId, from: this);

  @override
  String toString() => r'serverSettingsProfileProvider';
}

/// The profile of the session on the chosen server. One a fallback chain led
/// there keeps that of the server it set out from.

@ProviderFor(activeSettingsProfile)
final activeSettingsProfileProvider = ActiveSettingsProfileProvider._();

/// The profile of the session on the chosen server. One a fallback chain led
/// there keeps that of the server it set out from.

final class ActiveSettingsProfileProvider
    extends
        $FunctionalProvider<
          SettingsProfile?,
          SettingsProfile?,
          SettingsProfile?
        >
    with $Provider<SettingsProfile?> {
  /// The profile of the session on the chosen server. One a fallback chain led
  /// there keeps that of the server it set out from.
  ActiveSettingsProfileProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeSettingsProfileProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeSettingsProfileHash();

  @$internal
  @override
  $ProviderElement<SettingsProfile?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SettingsProfile? create(Ref ref) {
    return activeSettingsProfile(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SettingsProfile? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SettingsProfile?>(value),
    );
  }
}

String _$activeSettingsProfileHash() =>
    r'a494e06f00b58371cb0b8f8caebc08a7f610d73a';

/// The server whose settings the session keeps where they differ from those of
/// the server it stands on.

@ProviderFor(foreignSettingsOwner)
final foreignSettingsOwnerProvider = ForeignSettingsOwnerProvider._();

/// The server whose settings the session keeps where they differ from those of
/// the server it stands on.

final class ForeignSettingsOwnerProvider
    extends $FunctionalProvider<Server?, Server?, Server?>
    with $Provider<Server?> {
  /// The server whose settings the session keeps where they differ from those of
  /// the server it stands on.
  ForeignSettingsOwnerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'foreignSettingsOwnerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$foreignSettingsOwnerHash();

  @$internal
  @override
  $ProviderElement<Server?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Server? create(Ref ref) {
    return foreignSettingsOwner(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Server? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Server?>(value),
    );
  }
}

String _$foreignSettingsOwnerHash() =>
    r'fc502ac419eeac393a096d54da3030d8fc4475b0';

@ProviderFor(standardSessionNetwork)
final standardSessionNetworkProvider = StandardSessionNetworkProvider._();

final class StandardSessionNetworkProvider
    extends $FunctionalProvider<SessionNetwork, SessionNetwork, SessionNetwork>
    with $Provider<SessionNetwork> {
  StandardSessionNetworkProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'standardSessionNetworkProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$standardSessionNetworkHash();

  @$internal
  @override
  $ProviderElement<SessionNetwork> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SessionNetwork create(Ref ref) {
    return standardSessionNetwork(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SessionNetwork value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SessionNetwork>(value),
    );
  }
}

String _$standardSessionNetworkHash() =>
    r'4eaccf255bf20245b4b85baf586327e0bee9cf25';

/// What the chosen server's session asks of the network, its profile in place.

@ProviderFor(activeSessionNetwork)
final activeSessionNetworkProvider = ActiveSessionNetworkProvider._();

/// What the chosen server's session asks of the network, its profile in place.

final class ActiveSessionNetworkProvider
    extends $FunctionalProvider<SessionNetwork, SessionNetwork, SessionNetwork>
    with $Provider<SessionNetwork> {
  /// What the chosen server's session asks of the network, its profile in place.
  ActiveSessionNetworkProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeSessionNetworkProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeSessionNetworkHash();

  @$internal
  @override
  $ProviderElement<SessionNetwork> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SessionNetwork create(Ref ref) {
    return activeSessionNetwork(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SessionNetwork value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SessionNetwork>(value),
    );
  }
}

String _$activeSessionNetworkHash() =>
    r'17ff2cdf270c9c32fbcd19e9c5637b3c2fa7b9de';

/// The network section as the settings screens show and change it.

@ProviderFor(EditedSessionNetwork)
final editedSessionNetworkProvider = EditedSessionNetworkProvider._();

/// The network section as the settings screens show and change it.
final class EditedSessionNetworkProvider
    extends $NotifierProvider<EditedSessionNetwork, SessionNetwork> {
  /// The network section as the settings screens show and change it.
  EditedSessionNetworkProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'editedSessionNetworkProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$editedSessionNetworkHash();

  @$internal
  @override
  EditedSessionNetwork create() => EditedSessionNetwork();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SessionNetwork value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SessionNetwork>(value),
    );
  }
}

String _$editedSessionNetworkHash() =>
    r'e78b58e0a0c22139e072a33bffd8c714d57c9d12';

/// The network section as the settings screens show and change it.

abstract class _$EditedSessionNetwork extends $Notifier<SessionNetwork> {
  SessionNetwork build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SessionNetwork, SessionNetwork>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SessionNetwork, SessionNetwork>,
              SessionNetwork,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
