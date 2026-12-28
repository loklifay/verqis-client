// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'glass_copies.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(glassCopies)
final glassCopiesProvider = GlassCopiesProvider._();

final class GlassCopiesProvider
    extends $FunctionalProvider<GlassCopies, GlassCopies, GlassCopies>
    with $Provider<GlassCopies> {
  GlassCopiesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'glassCopiesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$glassCopiesHash();

  @$internal
  @override
  $ProviderElement<GlassCopies> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GlassCopies create(Ref ref) {
    return glassCopies(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GlassCopies value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GlassCopies>(value),
    );
  }
}

String _$glassCopiesHash() => r'a19a0be3afa62a74d419567189810ac6180632f5';
