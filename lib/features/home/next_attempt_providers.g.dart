// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'next_attempt_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The try the desktop service owes a session that broke, or a start that
/// failed on the network it had waited for. Kept through a failure.

@ProviderFor(ServiceAttemptController)
final serviceAttemptControllerProvider = ServiceAttemptControllerProvider._();

/// The try the desktop service owes a session that broke, or a start that
/// failed on the network it had waited for. Kept through a failure.
final class ServiceAttemptControllerProvider
    extends $NotifierProvider<ServiceAttemptController, NextAttempt?> {
  /// The try the desktop service owes a session that broke, or a start that
  /// failed on the network it had waited for. Kept through a failure.
  ServiceAttemptControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceAttemptControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceAttemptControllerHash();

  @$internal
  @override
  ServiceAttemptController create() => ServiceAttemptController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NextAttempt? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NextAttempt?>(value),
    );
  }
}

String _$serviceAttemptControllerHash() =>
    r'31b2e2c3e45e5e2b5c73193289f09266dfbb7448';

/// The try the desktop service owes a session that broke, or a start that
/// failed on the network it had waited for. Kept through a failure.

abstract class _$ServiceAttemptController extends $Notifier<NextAttempt?> {
  NextAttempt? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<NextAttempt?, NextAttempt?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<NextAttempt?, NextAttempt?>,
              NextAttempt?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The next step of this window's own walk over the ways in.

@ProviderFor(WalkAttemptController)
final walkAttemptControllerProvider = WalkAttemptControllerProvider._();

/// The next step of this window's own walk over the ways in.
final class WalkAttemptControllerProvider
    extends $NotifierProvider<WalkAttemptController, NextAttempt?> {
  /// The next step of this window's own walk over the ways in.
  WalkAttemptControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'walkAttemptControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$walkAttemptControllerHash();

  @$internal
  @override
  WalkAttemptController create() => WalkAttemptController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NextAttempt? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NextAttempt?>(value),
    );
  }
}

String _$walkAttemptControllerHash() =>
    r'89e9dd0ddd5750060fcd8e5f2698ad910a565504';

/// The next step of this window's own walk over the ways in.

abstract class _$WalkAttemptController extends $Notifier<NextAttempt?> {
  NextAttempt? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<NextAttempt?, NextAttempt?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<NextAttempt?, NextAttempt?>,
              NextAttempt?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The sooner of the two, null while a tunnel is up or on its way and in a
/// pause. A start the service waits with is not on its way.

@ProviderFor(nextAttempt)
final nextAttemptProvider = NextAttemptProvider._();

/// The sooner of the two, null while a tunnel is up or on its way and in a
/// pause. A start the service waits with is not on its way.

final class NextAttemptProvider
    extends $FunctionalProvider<NextAttempt?, NextAttempt?, NextAttempt?>
    with $Provider<NextAttempt?> {
  /// The sooner of the two, null while a tunnel is up or on its way and in a
  /// pause. A start the service waits with is not on its way.
  NextAttemptProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'nextAttemptProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nextAttemptHash();

  @$internal
  @override
  $ProviderElement<NextAttempt?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  NextAttempt? create(Ref ref) {
    return nextAttempt(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NextAttempt? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NextAttempt?>(value),
    );
  }
}

String _$nextAttemptHash() => r'6786694b68cff88a986362455deec981dd96cd48';

/// Ticks only for the leaf that draws it, as [PauseCountdownController] does.

@ProviderFor(NextAttemptCountdown)
final nextAttemptCountdownProvider = NextAttemptCountdownProvider._();

/// Ticks only for the leaf that draws it, as [PauseCountdownController] does.
final class NextAttemptCountdownProvider
    extends $NotifierProvider<NextAttemptCountdown, Duration> {
  /// Ticks only for the leaf that draws it, as [PauseCountdownController] does.
  NextAttemptCountdownProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'nextAttemptCountdownProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nextAttemptCountdownHash();

  @$internal
  @override
  NextAttemptCountdown create() => NextAttemptCountdown();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration>(value),
    );
  }
}

String _$nextAttemptCountdownHash() =>
    r'0e1202bf920a8505dd6c5ee835c25ca89fa9340c';

/// Ticks only for the leaf that draws it, as [PauseCountdownController] does.

abstract class _$NextAttemptCountdown extends $Notifier<Duration> {
  Duration build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Duration, Duration>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Duration, Duration>,
              Duration,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether a stop is what opens the network: the soft kill switch closed it
/// after a session that broke, and nothing is up or coming.

@ProviderFor(networkOpensByStop)
final networkOpensByStopProvider = NetworkOpensByStopProvider._();

/// Whether a stop is what opens the network: the soft kill switch closed it
/// after a session that broke, and nothing is up or coming.

final class NetworkOpensByStopProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether a stop is what opens the network: the soft kill switch closed it
  /// after a session that broke, and nothing is up or coming.
  NetworkOpensByStopProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkOpensByStopProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkOpensByStopHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return networkOpensByStop(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$networkOpensByStopHash() =>
    r'a42179e2982bbcd504a652cf54ec1ce0a4d5df98';
