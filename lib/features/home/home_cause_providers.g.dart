// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'home_cause_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(homeWarnings)
final homeWarningsProvider = HomeWarningsProvider._();

final class HomeWarningsProvider
    extends $FunctionalProvider<HomeWarnings, HomeWarnings, HomeWarnings>
    with $Provider<HomeWarnings> {
  HomeWarningsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'homeWarningsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$homeWarningsHash();

  @$internal
  @override
  $ProviderElement<HomeWarnings> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  HomeWarnings create(Ref ref) {
    return homeWarnings(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(HomeWarnings value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<HomeWarnings>(value),
    );
  }
}

String _$homeWarningsHash() => r'7198f38601d13dcc26ee80d2c50312c65c76dd9b';

/// A listener rather than a watch: a rebuild would cancel the waiting timers.

@ProviderFor(HomeCauseController)
final homeCauseControllerProvider = HomeCauseControllerProvider._();

/// A listener rather than a watch: a rebuild would cancel the waiting timers.
final class HomeCauseControllerProvider
    extends $NotifierProvider<HomeCauseController, HomeWarning?> {
  /// A listener rather than a watch: a rebuild would cancel the waiting timers.
  HomeCauseControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'homeCauseControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$homeCauseControllerHash();

  @$internal
  @override
  HomeCauseController create() => HomeCauseController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(HomeWarning? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<HomeWarning?>(value),
    );
  }
}

String _$homeCauseControllerHash() =>
    r'126ebce8906caed044df1aa62204b4820dcc48ea';

/// A listener rather than a watch: a rebuild would cancel the waiting timers.

abstract class _$HomeCauseController extends $Notifier<HomeWarning?> {
  HomeWarning? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<HomeWarning?, HomeWarning?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<HomeWarning?, HomeWarning?>,
              HomeWarning?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
