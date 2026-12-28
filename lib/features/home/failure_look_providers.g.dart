// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'failure_look_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The way into the active server a look may start at now, null while there is
/// none. Of the ways a walk tried, one over TCP says the most of itself.

@ProviderFor(failureLookTarget)
final failureLookTargetProvider = FailureLookTargetProvider._();

/// The way into the active server a look may start at now, null while there is
/// none. Of the ways a walk tried, one over TCP says the most of itself.

final class FailureLookTargetProvider
    extends
        $FunctionalProvider<
          ConnectionVariant?,
          ConnectionVariant?,
          ConnectionVariant?
        >
    with $Provider<ConnectionVariant?> {
  /// The way into the active server a look may start at now, null while there is
  /// none. Of the ways a walk tried, one over TCP says the most of itself.
  FailureLookTargetProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'failureLookTargetProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$failureLookTargetHash();

  @$internal
  @override
  $ProviderElement<ConnectionVariant?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ConnectionVariant? create(Ref ref) {
    return failureLookTarget(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ConnectionVariant? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ConnectionVariant?>(value),
    );
  }
}

String _$failureLookTargetHash() => r'e236a8846e8a898420c379a7132af065b2b5b19e';

/// Whether the home screen has a failure to explain. A network with no way out
/// explains itself.

@ProviderFor(failureLookOffered)
final failureLookOfferedProvider = FailureLookOfferedProvider._();

/// Whether the home screen has a failure to explain. A network with no way out
/// explains itself.

final class FailureLookOfferedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the home screen has a failure to explain. A network with no way out
  /// explains itself.
  FailureLookOfferedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'failureLookOfferedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$failureLookOfferedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return failureLookOffered(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$failureLookOfferedHash() =>
    r'259037e8729de8946d6b671f64daed45fb90e109';

/// Kept in memory until the application closes, so a later snapshot carries
/// the last look.

@ProviderFor(FailureLookController)
final failureLookControllerProvider = FailureLookControllerProvider._();

/// Kept in memory until the application closes, so a later snapshot carries
/// the last look.
final class FailureLookControllerProvider
    extends $NotifierProvider<FailureLookController, FailureLookReport?> {
  /// Kept in memory until the application closes, so a later snapshot carries
  /// the last look.
  FailureLookControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'failureLookControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$failureLookControllerHash();

  @$internal
  @override
  FailureLookController create() => FailureLookController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FailureLookReport? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FailureLookReport?>(value),
    );
  }
}

String _$failureLookControllerHash() =>
    r'8ba9a8231a0bde7b7b09477ef1843f4ff91af128';

/// Kept in memory until the application closes, so a later snapshot carries
/// the last look.

abstract class _$FailureLookController extends $Notifier<FailureLookReport?> {
  FailureLookReport? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<FailureLookReport?, FailureLookReport?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<FailureLookReport?, FailureLookReport?>,
              FailureLookReport?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
