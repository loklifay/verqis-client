// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'dpi_engine_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The desktop service holds zapret2, Android writes the handshakes in its own
/// router.

@ProviderFor(dpiEngine)
final dpiEngineProvider = DpiEngineProvider._();

/// The desktop service holds zapret2, Android writes the handshakes in its own
/// router.

final class DpiEngineProvider
    extends $FunctionalProvider<DpiEngine, DpiEngine, DpiEngine>
    with $Provider<DpiEngine> {
  /// The desktop service holds zapret2, Android writes the handshakes in its own
  /// router.
  DpiEngineProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiEngineProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiEngineHash();

  @$internal
  @override
  $ProviderElement<DpiEngine> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DpiEngine create(Ref ref) {
    return dpiEngine(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiEngine value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiEngine>(value),
    );
  }
}

String _$dpiEngineHash() => r'99b499b6c222fb147e3728432cf5580a9cda2a92';

/// Kept alive: the next connection's config is built from it on the way into
/// `start`, where nothing can wait for a rebuild.

@ProviderFor(DpiEngineController)
final dpiEngineControllerProvider = DpiEngineControllerProvider._();

/// Kept alive: the next connection's config is built from it on the way into
/// `start`, where nothing can wait for a rebuild.
final class DpiEngineControllerProvider
    extends $AsyncNotifierProvider<DpiEngineController, DpiEngineStatus> {
  /// Kept alive: the next connection's config is built from it on the way into
  /// `start`, where nothing can wait for a rebuild.
  DpiEngineControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiEngineControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiEngineControllerHash();

  @$internal
  @override
  DpiEngineController create() => DpiEngineController();
}

String _$dpiEngineControllerHash() =>
    r'5eca13fdd4db4e1ccb761e9f538e4448ce35b9e2';

/// Kept alive: the next connection's config is built from it on the way into
/// `start`, where nothing can wait for a rebuild.

abstract class _$DpiEngineController extends $AsyncNotifier<DpiEngineStatus> {
  FutureOr<DpiEngineStatus> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<DpiEngineStatus>, DpiEngineStatus>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<DpiEngineStatus>, DpiEngineStatus>,
              AsyncValue<DpiEngineStatus>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Null while nothing was asked for. Kept alive, as the card that began it may
/// be left meanwhile. The outcome stays until the next task.

@ProviderFor(DpiEngineWorkController)
final dpiEngineWorkControllerProvider = DpiEngineWorkControllerProvider._();

/// Null while nothing was asked for. Kept alive, as the card that began it may
/// be left meanwhile. The outcome stays until the next task.
final class DpiEngineWorkControllerProvider
    extends $NotifierProvider<DpiEngineWorkController, DpiEngineWork?> {
  /// Null while nothing was asked for. Kept alive, as the card that began it may
  /// be left meanwhile. The outcome stays until the next task.
  DpiEngineWorkControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiEngineWorkControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiEngineWorkControllerHash();

  @$internal
  @override
  DpiEngineWorkController create() => DpiEngineWorkController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiEngineWork? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiEngineWork?>(value),
    );
  }
}

String _$dpiEngineWorkControllerHash() =>
    r'0b42ea9576a8dc4086a149e296fedd7142038e9f';

/// Null while nothing was asked for. Kept alive, as the card that began it may
/// be left meanwhile. The outcome stays until the next task.

abstract class _$DpiEngineWorkController extends $Notifier<DpiEngineWork?> {
  DpiEngineWork? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DpiEngineWork?, DpiEngineWork?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DpiEngineWork?, DpiEngineWork?>,
              DpiEngineWork?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What winws2 beside the live session is doing, as the service reports it.

@ProviderFor(DpiEngineStateController)
final dpiEngineStateControllerProvider = DpiEngineStateControllerProvider._();

/// What winws2 beside the live session is doing, as the service reports it.
final class DpiEngineStateControllerProvider
    extends $NotifierProvider<DpiEngineStateController, DpiEngineState> {
  /// What winws2 beside the live session is doing, as the service reports it.
  DpiEngineStateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiEngineStateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiEngineStateControllerHash();

  @$internal
  @override
  DpiEngineStateController create() => DpiEngineStateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiEngineState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiEngineState>(value),
    );
  }
}

String _$dpiEngineStateControllerHash() =>
    r'189b387cd16dd355a3697344123401895123f98e';

/// What winws2 beside the live session is doing, as the service reports it.

abstract class _$DpiEngineStateController extends $Notifier<DpiEngineState> {
  DpiEngineState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DpiEngineState, DpiEngineState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DpiEngineState, DpiEngineState>,
              DpiEngineState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
