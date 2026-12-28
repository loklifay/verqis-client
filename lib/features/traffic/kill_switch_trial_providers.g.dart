// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'kill_switch_trial_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether the strict mode can be tried: from the off mode, under a service
/// that takes it back.

@ProviderFor(killSwitchTrialOffer)
final killSwitchTrialOfferProvider = KillSwitchTrialOfferProvider._();

/// Whether the strict mode can be tried: from the off mode, under a service
/// that takes it back.

final class KillSwitchTrialOfferProvider
    extends
        $FunctionalProvider<
          KillSwitchTrialOffer,
          KillSwitchTrialOffer,
          KillSwitchTrialOffer
        >
    with $Provider<KillSwitchTrialOffer> {
  /// Whether the strict mode can be tried: from the off mode, under a service
  /// that takes it back.
  KillSwitchTrialOfferProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'killSwitchTrialOfferProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$killSwitchTrialOfferHash();

  @$internal
  @override
  $ProviderElement<KillSwitchTrialOffer> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  KillSwitchTrialOffer create(Ref ref) {
    return killSwitchTrialOffer(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(KillSwitchTrialOffer value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<KillSwitchTrialOffer>(value),
    );
  }
}

String _$killSwitchTrialOfferHash() =>
    r'3b1e4f18e501cc26099df619b2d3e394c8626f7f';

/// The trial itself belongs to the service, which ends it with no window open.

@ProviderFor(KillSwitchTrialController)
final killSwitchTrialControllerProvider = KillSwitchTrialControllerProvider._();

/// The trial itself belongs to the service, which ends it with no window open.
final class KillSwitchTrialControllerProvider
    extends $NotifierProvider<KillSwitchTrialController, bool> {
  /// The trial itself belongs to the service, which ends it with no window open.
  KillSwitchTrialControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'killSwitchTrialControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$killSwitchTrialControllerHash();

  @$internal
  @override
  KillSwitchTrialController create() => KillSwitchTrialController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$killSwitchTrialControllerHash() =>
    r'0eae1a803e24ac37a3fc5f50d9b4904b27d19e35';

/// The trial itself belongs to the service, which ends it with no window open.

abstract class _$KillSwitchTrialController extends $Notifier<bool> {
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
