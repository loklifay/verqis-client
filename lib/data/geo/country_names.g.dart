// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'country_names.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept alive: the screen reopens often, and the tables never change.

@ProviderFor(countryNames)
final countryNamesProvider = CountryNamesFamily._();

/// Kept alive: the screen reopens often, and the tables never change.

final class CountryNamesProvider
    extends
        $FunctionalProvider<
          AsyncValue<CountryNames>,
          CountryNames,
          FutureOr<CountryNames>
        >
    with $FutureModifier<CountryNames>, $FutureProvider<CountryNames> {
  /// Kept alive: the screen reopens often, and the tables never change.
  CountryNamesProvider._({
    required CountryNamesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'countryNamesProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$countryNamesHash();

  @override
  String toString() {
    return r'countryNamesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<CountryNames> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<CountryNames> create(Ref ref) {
    final argument = this.argument as String;
    return countryNames(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CountryNamesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$countryNamesHash() => r'7656ba65f5691441b5d9b78f0bcca1afea4f7a1d';

/// Kept alive: the screen reopens often, and the tables never change.

final class CountryNamesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<CountryNames>, String> {
  CountryNamesFamily._()
    : super(
        retry: null,
        name: r'countryNamesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// Kept alive: the screen reopens often, and the tables never change.

  CountryNamesProvider call(String language) =>
      CountryNamesProvider._(argument: language, from: this);

  @override
  String toString() => r'countryNamesProvider';
}
