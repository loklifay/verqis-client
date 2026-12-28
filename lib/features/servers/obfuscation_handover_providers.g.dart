// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'obfuscation_handover_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Wired at the composition root only: a widget test that raises a tunnel
/// must not reach out.

@ProviderFor(obfuscationFetch)
final obfuscationFetchProvider = ObfuscationFetchProvider._();

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not reach out.

final class ObfuscationFetchProvider
    extends
        $FunctionalProvider<ResponderFetch?, ResponderFetch?, ResponderFetch?>
    with $Provider<ResponderFetch?> {
  /// Wired at the composition root only: a widget test that raises a tunnel
  /// must not reach out.
  ObfuscationFetchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'obfuscationFetchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$obfuscationFetchHash();

  @$internal
  @override
  $ProviderElement<ResponderFetch?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ResponderFetch? create(Ref ref) {
    return obfuscationFetch(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ResponderFetch? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ResponderFetch?>(value),
    );
  }
}

String _$obfuscationFetchHash() => r'690ceced09fad9cc2af2c2dcc4fcecacc9cfc9e7';

/// Asked once a session of a key that carries the mark has settled. The set
/// its server prepared becomes the container's second one, tried by the
/// fallback. A server holding none takes it away, a silent one changes nothing.

@ProviderFor(obfuscationArrival)
final obfuscationArrivalProvider = ObfuscationArrivalProvider._();

/// Asked once a session of a key that carries the mark has settled. The set
/// its server prepared becomes the container's second one, tried by the
/// fallback. A server holding none takes it away, a silent one changes nothing.

final class ObfuscationArrivalProvider
    extends $FunctionalProvider<AsyncValue<void>, void, FutureOr<void>>
    with $FutureModifier<void>, $FutureProvider<void> {
  /// Asked once a session of a key that carries the mark has settled. The set
  /// its server prepared becomes the container's second one, tried by the
  /// fallback. A server holding none takes it away, a silent one changes nothing.
  ObfuscationArrivalProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'obfuscationArrivalProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$obfuscationArrivalHash();

  @$internal
  @override
  $FutureProviderElement<void> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<void> create(Ref ref) {
    return obfuscationArrival(ref);
  }
}

String _$obfuscationArrivalHash() =>
    r'f3e738ca07d4e2073a4aa92ab73557808d823cf8';
