// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connection_fallback_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// A chain waiting between two ways in shows as connecting, not disconnected,
/// and so does a session whose routes are still going in: it carries nothing yet.

@ProviderFor(displayedConnectionStatus)
final displayedConnectionStatusProvider = DisplayedConnectionStatusProvider._();

/// A chain waiting between two ways in shows as connecting, not disconnected,
/// and so does a session whose routes are still going in: it carries nothing yet.

final class DisplayedConnectionStatusProvider
    extends
        $FunctionalProvider<
          ConnectionStatus,
          ConnectionStatus,
          ConnectionStatus
        >
    with $Provider<ConnectionStatus> {
  /// A chain waiting between two ways in shows as connecting, not disconnected,
  /// and so does a session whose routes are still going in: it carries nothing yet.
  DisplayedConnectionStatusProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'displayedConnectionStatusProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$displayedConnectionStatusHash();

  @$internal
  @override
  $ProviderElement<ConnectionStatus> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ConnectionStatus create(Ref ref) {
    return displayedConnectionStatus(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ConnectionStatus value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ConnectionStatus>(value),
    );
  }
}

String _$displayedConnectionStatusHash() =>
    r'0cbdc79e68a74129c31697c542761b1e37e8a333';

@ProviderFor(HandshakeThresholdController)
final handshakeThresholdControllerProvider =
    HandshakeThresholdControllerProvider._();

final class HandshakeThresholdControllerProvider
    extends
        $NotifierProvider<HandshakeThresholdController, HandshakeThreshold> {
  HandshakeThresholdControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'handshakeThresholdControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$handshakeThresholdControllerHash();

  @$internal
  @override
  HandshakeThresholdController create() => HandshakeThresholdController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(HandshakeThreshold value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<HandshakeThreshold>(value),
    );
  }
}

String _$handshakeThresholdControllerHash() =>
    r'94b6a9ab0ff7d4162b1416035ff94902cecbdd8c';

abstract class _$HandshakeThresholdController
    extends $Notifier<HandshakeThreshold> {
  HandshakeThreshold build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<HandshakeThreshold, HandshakeThreshold>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<HandshakeThreshold, HandshakeThreshold>,
              HandshakeThreshold,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Monotonic, so a corrected wall clock is not measured as a slow rise.

@ProviderFor(riseClock)
final riseClockProvider = RiseClockProvider._();

/// Monotonic, so a corrected wall clock is not measured as a slow rise.

final class RiseClockProvider
    extends
        $FunctionalProvider<
          Duration Function(),
          Duration Function(),
          Duration Function()
        >
    with $Provider<Duration Function()> {
  /// Monotonic, so a corrected wall clock is not measured as a slow rise.
  RiseClockProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'riseClockProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$riseClockHash();

  @$internal
  @override
  $ProviderElement<Duration Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Duration Function() create(Ref ref) {
    return riseClock(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration Function()>(value),
    );
  }
}

String _$riseClockHash() => r'009d6990fb068776367b56f1eb6a848f32c77b94';

@ProviderFor(LastGoodVariantController)
final lastGoodVariantControllerProvider = LastGoodVariantControllerProvider._();

final class LastGoodVariantControllerProvider
    extends $NotifierProvider<LastGoodVariantController, LastGoodVariants> {
  LastGoodVariantControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'lastGoodVariantControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$lastGoodVariantControllerHash();

  @$internal
  @override
  LastGoodVariantController create() => LastGoodVariantController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LastGoodVariants value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LastGoodVariants>(value),
    );
  }
}

String _$lastGoodVariantControllerHash() =>
    r'aaef440c9854867ff9de0c207517d6302dd135ba';

abstract class _$LastGoodVariantController extends $Notifier<LastGoodVariants> {
  LastGoodVariants build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<LastGoodVariants, LastGoodVariants>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<LastGoodVariants, LastGoodVariants>,
              LastGoodVariants,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(VariantStrikesController)
final variantStrikesControllerProvider = VariantStrikesControllerProvider._();

final class VariantStrikesControllerProvider
    extends $NotifierProvider<VariantStrikesController, VariantStrikes> {
  VariantStrikesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'variantStrikesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$variantStrikesControllerHash();

  @$internal
  @override
  VariantStrikesController create() => VariantStrikesController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(VariantStrikes value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<VariantStrikes>(value),
    );
  }
}

String _$variantStrikesControllerHash() =>
    r'2dd4bcf93445a62d1373c0c8a3dbb06ccdc52fe4';

abstract class _$VariantStrikesController extends $Notifier<VariantStrikes> {
  VariantStrikes build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<VariantStrikes, VariantStrikes>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<VariantStrikes, VariantStrikes>,
              VariantStrikes,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Walks every way in, in order, and owns only that policy. The tunnel belongs
/// to [ConnectionStateController], so the button and the tray call this one.

@ProviderFor(ConnectionFallbackController)
final connectionFallbackControllerProvider =
    ConnectionFallbackControllerProvider._();

/// Walks every way in, in order, and owns only that policy. The tunnel belongs
/// to [ConnectionStateController], so the button and the tray call this one.
final class ConnectionFallbackControllerProvider
    extends $NotifierProvider<ConnectionFallbackController, FallbackState> {
  /// Walks every way in, in order, and owns only that policy. The tunnel belongs
  /// to [ConnectionStateController], so the button and the tray call this one.
  ConnectionFallbackControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectionFallbackControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectionFallbackControllerHash();

  @$internal
  @override
  ConnectionFallbackController create() => ConnectionFallbackController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FallbackState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FallbackState>(value),
    );
  }
}

String _$connectionFallbackControllerHash() =>
    r'b3978a6cca9eb0886b3e17b0f658965ba19bf866';

/// Walks every way in, in order, and owns only that policy. The tunnel belongs
/// to [ConnectionStateController], so the button and the tray call this one.

abstract class _$ConnectionFallbackController extends $Notifier<FallbackState> {
  FallbackState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<FallbackState, FallbackState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<FallbackState, FallbackState>,
              FallbackState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
