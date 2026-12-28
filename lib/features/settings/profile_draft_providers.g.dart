// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'profile_draft_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Applies the draft of profile [id]: one offer to the session, one write.

@ProviderFor(ProfileDraftApplying)
final profileDraftApplyingProvider = ProfileDraftApplyingFamily._();

/// Applies the draft of profile [id]: one offer to the session, one write.
final class ProfileDraftApplyingProvider
    extends $NotifierProvider<ProfileDraftApplying, DraftApplying> {
  /// Applies the draft of profile [id]: one offer to the session, one write.
  ProfileDraftApplyingProvider._({
    required ProfileDraftApplyingFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'profileDraftApplyingProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileDraftApplyingHash();

  @override
  String toString() {
    return r'profileDraftApplyingProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  ProfileDraftApplying create() => ProfileDraftApplying();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DraftApplying value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DraftApplying>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ProfileDraftApplyingProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileDraftApplyingHash() =>
    r'83a0b56a3947b6962886983525db46b31d1d2db3';

/// Applies the draft of profile [id]: one offer to the session, one write.

final class ProfileDraftApplyingFamily extends $Family
    with
        $ClassFamilyOverride<
          ProfileDraftApplying,
          DraftApplying,
          DraftApplying,
          DraftApplying,
          String
        > {
  ProfileDraftApplyingFamily._()
    : super(
        retry: null,
        name: r'profileDraftApplyingProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Applies the draft of profile [id]: one offer to the session, one write.

  ProfileDraftApplyingProvider call(String id) =>
      ProfileDraftApplyingProvider._(argument: id, from: this);

  @override
  String toString() => r'profileDraftApplyingProvider';
}

/// Applies the draft of profile [id]: one offer to the session, one write.

abstract class _$ProfileDraftApplying extends $Notifier<DraftApplying> {
  late final _$args = ref.$arg as String;
  String get id => _$args;

  DraftApplying build(String id);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DraftApplying, DraftApplying>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DraftApplying, DraftApplying>,
              DraftApplying,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

/// The servers a session of which runs under profile [id], in the order of the
/// list.

@ProviderFor(profileServers)
final profileServersProvider = ProfileServersFamily._();

/// The servers a session of which runs under profile [id], in the order of the
/// list.

final class ProfileServersProvider
    extends $FunctionalProvider<List<Server>, List<Server>, List<Server>>
    with $Provider<List<Server>> {
  /// The servers a session of which runs under profile [id], in the order of the
  /// list.
  ProfileServersProvider._({
    required ProfileServersFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'profileServersProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileServersHash();

  @override
  String toString() {
    return r'profileServersProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<List<Server>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  List<Server> create(Ref ref) {
    final argument = this.argument as String;
    return profileServers(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<Server> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<Server>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ProfileServersProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileServersHash() => r'1e7595ce523824fae470fa4595eff0ddb49e2c92';

/// The servers a session of which runs under profile [id], in the order of the
/// list.

final class ProfileServersFamily extends $Family
    with $FunctionalFamilyOverride<List<Server>, String> {
  ProfileServersFamily._()
    : super(
        retry: null,
        name: r'profileServersProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The servers a session of which runs under profile [id], in the order of the
  /// list.

  ProfileServersProvider call(String id) =>
      ProfileServersProvider._(argument: id, from: this);

  @override
  String toString() => r'profileServersProvider';
}

/// Whether the session now up runs under profile [id].

@ProviderFor(profileCarriesSession)
final profileCarriesSessionProvider = ProfileCarriesSessionFamily._();

/// Whether the session now up runs under profile [id].

final class ProfileCarriesSessionProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the session now up runs under profile [id].
  ProfileCarriesSessionProvider._({
    required ProfileCarriesSessionFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'profileCarriesSessionProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileCarriesSessionHash();

  @override
  String toString() {
    return r'profileCarriesSessionProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    final argument = this.argument as String;
    return profileCarriesSession(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ProfileCarriesSessionProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileCarriesSessionHash() =>
    r'6d6a86e02e768632def8f8ecca2ae7e5c64ca138';

/// Whether the session now up runs under profile [id].

final class ProfileCarriesSessionFamily extends $Family
    with $FunctionalFamilyOverride<bool, String> {
  ProfileCarriesSessionFamily._()
    : super(
        retry: null,
        name: r'profileCarriesSessionProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Whether the session now up runs under profile [id].

  ProfileCarriesSessionProvider call(String id) =>
      ProfileCarriesSessionProvider._(argument: id, from: this);

  @override
  String toString() => r'profileCarriesSessionProvider';
}

/// What a session under profile [id] runs by, as stored and as the draft would
/// leave it.

@ProviderFor(profileDraftPolicies)
final profileDraftPoliciesProvider = ProfileDraftPoliciesFamily._();

/// What a session under profile [id] runs by, as stored and as the draft would
/// leave it.

final class ProfileDraftPoliciesProvider
    extends
        $FunctionalProvider<
          ({TrafficPolicy after, TrafficPolicy before})?,
          ({TrafficPolicy after, TrafficPolicy before})?,
          ({TrafficPolicy after, TrafficPolicy before})?
        >
    with $Provider<({TrafficPolicy after, TrafficPolicy before})?> {
  /// What a session under profile [id] runs by, as stored and as the draft would
  /// leave it.
  ProfileDraftPoliciesProvider._({
    required ProfileDraftPoliciesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'profileDraftPoliciesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileDraftPoliciesHash();

  @override
  String toString() {
    return r'profileDraftPoliciesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<({TrafficPolicy after, TrafficPolicy before})?>
  $createElement($ProviderPointer pointer) => $ProviderElement(pointer);

  @override
  ({TrafficPolicy after, TrafficPolicy before})? create(Ref ref) {
    final argument = this.argument as String;
    return profileDraftPolicies(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(
    ({TrafficPolicy after, TrafficPolicy before})? value,
  ) {
    return $ProviderOverride(
      origin: this,
      providerOverride:
          $SyncValueProvider<({TrafficPolicy after, TrafficPolicy before})?>(
            value,
          ),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ProfileDraftPoliciesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileDraftPoliciesHash() =>
    r'117e1f2be9a91250d7ac0e8f4dbfd4c4d8d0b010';

/// What a session under profile [id] runs by, as stored and as the draft would
/// leave it.

final class ProfileDraftPoliciesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          ({TrafficPolicy after, TrafficPolicy before})?,
          String
        > {
  ProfileDraftPoliciesFamily._()
    : super(
        retry: null,
        name: r'profileDraftPoliciesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// What a session under profile [id] runs by, as stored and as the draft would
  /// leave it.

  ProfileDraftPoliciesProvider call(String id) =>
      ProfileDraftPoliciesProvider._(argument: id, from: this);

  @override
  String toString() => r'profileDraftPoliciesProvider';
}

/// The control names the draft of profile [id] sends another way, or leaves
/// with no certain one.

@ProviderFor(profileDraftControls)
final profileDraftControlsProvider = ProfileDraftControlsFamily._();

/// The control names the draft of profile [id] sends another way, or leaves
/// with no certain one.

final class ProfileDraftControlsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ControlCheck>>,
          List<ControlCheck>,
          FutureOr<List<ControlCheck>>
        >
    with
        $FutureModifier<List<ControlCheck>>,
        $FutureProvider<List<ControlCheck>> {
  /// The control names the draft of profile [id] sends another way, or leaves
  /// with no certain one.
  ProfileDraftControlsProvider._({
    required ProfileDraftControlsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'profileDraftControlsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileDraftControlsHash();

  @override
  String toString() {
    return r'profileDraftControlsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<ControlCheck>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<ControlCheck>> create(Ref ref) {
    final argument = this.argument as String;
    return profileDraftControls(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ProfileDraftControlsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileDraftControlsHash() =>
    r'b2e79381407edbde795844e40020467bed80f3c5';

/// The control names the draft of profile [id] sends another way, or leaves
/// with no certain one.

final class ProfileDraftControlsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<ControlCheck>>, String> {
  ProfileDraftControlsFamily._()
    : super(
        retry: null,
        name: r'profileDraftControlsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The control names the draft of profile [id] sends another way, or leaves
  /// with no certain one.

  ProfileDraftControlsProvider call(String id) =>
      ProfileDraftControlsProvider._(argument: id, from: this);

  @override
  String toString() => r'profileDraftControlsProvider';
}

/// The installed Android apps the draft of profile [id] sends another way, by
/// the application lists alone. An app kept off the network is in neither way.

@ProviderFor(profileDraftApps)
final profileDraftAppsProvider = ProfileDraftAppsFamily._();

/// The installed Android apps the draft of profile [id] sends another way, by
/// the application lists alone. An app kept off the network is in neither way.

final class ProfileDraftAppsProvider
    extends $FunctionalProvider<List<MovedApp>, List<MovedApp>, List<MovedApp>>
    with $Provider<List<MovedApp>> {
  /// The installed Android apps the draft of profile [id] sends another way, by
  /// the application lists alone. An app kept off the network is in neither way.
  ProfileDraftAppsProvider._({
    required ProfileDraftAppsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'profileDraftAppsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileDraftAppsHash();

  @override
  String toString() {
    return r'profileDraftAppsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<List<MovedApp>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  List<MovedApp> create(Ref ref) {
    final argument = this.argument as String;
    return profileDraftApps(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<MovedApp> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<MovedApp>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ProfileDraftAppsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileDraftAppsHash() => r'20e02e016d86477ef36c7165215f7fdc8cc4c328';

/// The installed Android apps the draft of profile [id] sends another way, by
/// the application lists alone. An app kept off the network is in neither way.

final class ProfileDraftAppsFamily extends $Family
    with $FunctionalFamilyOverride<List<MovedApp>, String> {
  ProfileDraftAppsFamily._()
    : super(
        retry: null,
        name: r'profileDraftAppsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The installed Android apps the draft of profile [id] sends another way, by
  /// the application lists alone. An app kept off the network is in neither way.

  ProfileDraftAppsProvider call(String id) =>
      ProfileDraftAppsProvider._(argument: id, from: this);

  @override
  String toString() => r'profileDraftAppsProvider';
}
