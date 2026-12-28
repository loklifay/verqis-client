// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'icon_picker.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Read from the asset manifest, so no second list of codes can drift.

@ProviderFor(flagCountries)
final flagCountriesProvider = FlagCountriesProvider._();

/// Read from the asset manifest, so no second list of codes can drift.

final class FlagCountriesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<String>>,
          List<String>,
          FutureOr<List<String>>
        >
    with $FutureModifier<List<String>>, $FutureProvider<List<String>> {
  /// Read from the asset manifest, so no second list of codes can drift.
  FlagCountriesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'flagCountriesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$flagCountriesHash();

  @$internal
  @override
  $FutureProviderElement<List<String>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<String>> create(Ref ref) {
    return flagCountries(ref);
  }
}

String _$flagCountriesHash() => r'4163366247e67efc257ff3d931b578db2bb1069b';
