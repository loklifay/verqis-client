// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'update_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null without a repository or release key, and in every test.

@ProviderFor(updateSource)
final updateSourceProvider = UpdateSourceProvider._();

/// Null without a repository or release key, and in every test.

final class UpdateSourceProvider
    extends $FunctionalProvider<UpdateSource?, UpdateSource?, UpdateSource?>
    with $Provider<UpdateSource?> {
  /// Null without a repository or release key, and in every test.
  UpdateSourceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateSourceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateSourceHash();

  @$internal
  @override
  $ProviderElement<UpdateSource?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  UpdateSource? create(Ref ref) {
    return updateSource(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UpdateSource? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UpdateSource?>(value),
    );
  }
}

String _$updateSourceHash() => r'76345e9015e58e5cdcc248e2e3a0e2ac822cb3b6';

/// Null where nothing ticks.

@ProviderFor(updateCheckTickInterval)
final updateCheckTickIntervalProvider = UpdateCheckTickIntervalProvider._();

/// Null where nothing ticks.

final class UpdateCheckTickIntervalProvider
    extends $FunctionalProvider<Duration?, Duration?, Duration?>
    with $Provider<Duration?> {
  /// Null where nothing ticks.
  UpdateCheckTickIntervalProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateCheckTickIntervalProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateCheckTickIntervalHash();

  @$internal
  @override
  $ProviderElement<Duration?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration? create(Ref ref) {
    return updateCheckTickInterval(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration?>(value),
    );
  }
}

String _$updateCheckTickIntervalHash() =>
    r'ff062e2f0520c99eb034297965de300d121d49e8';

@ProviderFor(updateInstaller)
final updateInstallerProvider = UpdateInstallerProvider._();

final class UpdateInstallerProvider
    extends
        $FunctionalProvider<
          UpdateInstaller?,
          UpdateInstaller?,
          UpdateInstaller?
        >
    with $Provider<UpdateInstaller?> {
  UpdateInstallerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateInstallerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateInstallerHash();

  @$internal
  @override
  $ProviderElement<UpdateInstaller?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  UpdateInstaller? create(Ref ref) {
    return updateInstaller(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UpdateInstaller? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UpdateInstaller?>(value),
    );
  }
}

String _$updateInstallerHash() => r'f7aa7eade56bb765202ee81973bc3767ce944c84';

/// Null in a build that does not say where its releases are.

@ProviderFor(releasesPage)
final releasesPageProvider = ReleasesPageProvider._();

/// Null in a build that does not say where its releases are.

final class ReleasesPageProvider extends $FunctionalProvider<Uri?, Uri?, Uri?>
    with $Provider<Uri?> {
  /// Null in a build that does not say where its releases are.
  ReleasesPageProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'releasesPageProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$releasesPageHash();

  @$internal
  @override
  $ProviderElement<Uri?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Uri? create(Ref ref) {
    return releasesPage(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Uri? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Uri?>(value),
    );
  }
}

String _$releasesPageHash() => r'4c9ee05c7ff64a54064b8eb4aec7ab78235118aa';

@ProviderFor(updatesSupported)
final updatesSupportedProvider = UpdatesSupportedProvider._();

final class UpdatesSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  UpdatesSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updatesSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updatesSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return updatesSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$updatesSupportedHash() => r'4eb7544ecc9c725e5e2439aa409f4e0471de3873';

@ProviderFor(UpdateAutoCheckController)
final updateAutoCheckControllerProvider = UpdateAutoCheckControllerProvider._();

final class UpdateAutoCheckControllerProvider
    extends $NotifierProvider<UpdateAutoCheckController, bool> {
  UpdateAutoCheckControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateAutoCheckControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateAutoCheckControllerHash();

  @$internal
  @override
  UpdateAutoCheckController create() => UpdateAutoCheckController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$updateAutoCheckControllerHash() =>
    r'df7f750c85fbb54279070f31585730ce61ebc9ff';

abstract class _$UpdateAutoCheckController extends $Notifier<bool> {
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

/// Why the running release was withdrawn, null while it stands.

@ProviderFor(RetractionController)
final retractionControllerProvider = RetractionControllerProvider._();

/// Why the running release was withdrawn, null while it stands.
final class RetractionControllerProvider
    extends $NotifierProvider<RetractionController, RetractionReason?> {
  /// Why the running release was withdrawn, null while it stands.
  RetractionControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'retractionControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$retractionControllerHash();

  @$internal
  @override
  RetractionController create() => RetractionController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RetractionReason? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RetractionReason?>(value),
    );
  }
}

String _$retractionControllerHash() =>
    r'005b276b33b725ec4b5eaf2710b965def90dc5a3';

/// Why the running release was withdrawn, null while it stands.

abstract class _$RetractionController extends $Notifier<RetractionReason?> {
  RetractionReason? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<RetractionReason?, RetractionReason?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<RetractionReason?, RetractionReason?>,
              RetractionReason?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(UpdateController)
final updateControllerProvider = UpdateControllerProvider._();

final class UpdateControllerProvider
    extends $NotifierProvider<UpdateController, UpdateState> {
  UpdateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateControllerHash();

  @$internal
  @override
  UpdateController create() => UpdateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UpdateState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UpdateState>(value),
    );
  }
}

String _$updateControllerHash() => r'08fbcafa41fec881ec00b9cc1d08be2133c996c5';

abstract class _$UpdateController extends $Notifier<UpdateState> {
  UpdateState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<UpdateState, UpdateState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<UpdateState, UpdateState>,
              UpdateState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
