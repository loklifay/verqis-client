// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'dpi_strategy_return.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The last strategy chosen on purpose and the one it took the place of, held
/// until the application closes.

@ProviderFor(DpiStrategySwapController)
final dpiStrategySwapControllerProvider = DpiStrategySwapControllerProvider._();

/// The last strategy chosen on purpose and the one it took the place of, held
/// until the application closes.
final class DpiStrategySwapControllerProvider
    extends $NotifierProvider<DpiStrategySwapController, DpiStrategySwap?> {
  /// The last strategy chosen on purpose and the one it took the place of, held
  /// until the application closes.
  DpiStrategySwapControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiStrategySwapControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiStrategySwapControllerHash();

  @$internal
  @override
  DpiStrategySwapController create() => DpiStrategySwapController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiStrategySwap? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiStrategySwap?>(value),
    );
  }
}

String _$dpiStrategySwapControllerHash() =>
    r'1e5aaefa5668f2c5db9b0068355c02e51e831c74';

/// The last strategy chosen on purpose and the one it took the place of, held
/// until the application closes.

abstract class _$DpiStrategySwapController extends $Notifier<DpiStrategySwap?> {
  DpiStrategySwap? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DpiStrategySwap?, DpiStrategySwap?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DpiStrategySwap?, DpiStrategySwap?>,
              DpiStrategySwap?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The strategy to return to, null once the chosen one was edited or reset.

@ProviderFor(previousDpiStrategy)
final previousDpiStrategyProvider = PreviousDpiStrategyProvider._();

/// The strategy to return to, null once the chosen one was edited or reset.

final class PreviousDpiStrategyProvider
    extends $FunctionalProvider<DpiStrategy?, DpiStrategy?, DpiStrategy?>
    with $Provider<DpiStrategy?> {
  /// The strategy to return to, null once the chosen one was edited or reset.
  PreviousDpiStrategyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'previousDpiStrategyProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$previousDpiStrategyHash();

  @$internal
  @override
  $ProviderElement<DpiStrategy?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DpiStrategy? create(Ref ref) {
    return previousDpiStrategy(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiStrategy? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiStrategy?>(value),
    );
  }
}

String _$previousDpiStrategyHash() =>
    r'fb71062fb2154be5c78405f250e379bcf4c92235';
