// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stalled_names_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The sites the running session moved into the tunnel, gone with it.

@ProviderFor(stalledNames)
final stalledNamesProvider = StalledNamesProvider._();

/// The sites the running session moved into the tunnel, gone with it.

final class StalledNamesProvider
    extends $FunctionalProvider<List<String>, List<String>, List<String>>
    with $Provider<List<String>> {
  /// The sites the running session moved into the tunnel, gone with it.
  StalledNamesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'stalledNamesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$stalledNamesHash();

  @$internal
  @override
  $ProviderElement<List<String>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  List<String> create(Ref ref) {
    return stalledNames(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$stalledNamesHash() => r'bcd19a8a4612c17f038d559e8857806c680a7e93';
