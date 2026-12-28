// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'split_driver_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The desktop service. Android uses `VpnService.Builder`.

@ProviderFor(splitDriver)
final splitDriverProvider = SplitDriverProvider._();

/// The desktop service. Android uses `VpnService.Builder`.

final class SplitDriverProvider
    extends $FunctionalProvider<SplitDriver, SplitDriver, SplitDriver>
    with $Provider<SplitDriver> {
  /// The desktop service. Android uses `VpnService.Builder`.
  SplitDriverProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'splitDriverProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$splitDriverHash();

  @$internal
  @override
  $ProviderElement<SplitDriver> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SplitDriver create(Ref ref) {
    return splitDriver(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SplitDriver value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SplitDriver>(value),
    );
  }
}

String _$splitDriverHash() => r'de16ab02ee6082aba78ddfdde7da737d526a177a';

/// Kept alive: the next connection's config is built from it on the way into
/// `start`, where nothing can wait for a rebuild.

@ProviderFor(SplitDriverController)
final splitDriverControllerProvider = SplitDriverControllerProvider._();

/// Kept alive: the next connection's config is built from it on the way into
/// `start`, where nothing can wait for a rebuild.
final class SplitDriverControllerProvider
    extends $AsyncNotifierProvider<SplitDriverController, SplitDriverStatus> {
  /// Kept alive: the next connection's config is built from it on the way into
  /// `start`, where nothing can wait for a rebuild.
  SplitDriverControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'splitDriverControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$splitDriverControllerHash();

  @$internal
  @override
  SplitDriverController create() => SplitDriverController();
}

String _$splitDriverControllerHash() =>
    r'8f4698dbd3f226d53fd0868ffcdc981efbe989f3';

/// Kept alive: the next connection's config is built from it on the way into
/// `start`, where nothing can wait for a rebuild.

abstract class _$SplitDriverController
    extends $AsyncNotifier<SplitDriverStatus> {
  FutureOr<SplitDriverStatus> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<SplitDriverStatus>, SplitDriverStatus>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<SplitDriverStatus>, SplitDriverStatus>,
              AsyncValue<SplitDriverStatus>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
