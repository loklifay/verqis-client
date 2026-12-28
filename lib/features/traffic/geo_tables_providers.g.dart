// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'geo_tables_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(geoCodesInUse)
final geoCodesInUseProvider = GeoCodesInUseProvider._();

final class GeoCodesInUseProvider
    extends $FunctionalProvider<GeoCodesInUse, GeoCodesInUse, GeoCodesInUse>
    with $Provider<GeoCodesInUse> {
  GeoCodesInUseProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoCodesInUseProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoCodesInUseHash();

  @$internal
  @override
  $ProviderElement<GeoCodesInUse> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GeoCodesInUse create(Ref ref) {
    return geoCodesInUse(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GeoCodesInUse value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GeoCodesInUse>(value),
    );
  }
}

String _$geoCodesInUseHash() => r'80293fca07fb51acda81129ad94fa7e0bbcf9aca';

/// Only a fresh download adds one: `geoip.dat` is published whole. Empty where
/// nothing is installed at all.

@ProviderFor(geoCountriesAwaited)
final geoCountriesAwaitedProvider = GeoCountriesAwaitedProvider._();

/// Only a fresh download adds one: `geoip.dat` is published whole. Empty where
/// nothing is installed at all.

final class GeoCountriesAwaitedProvider
    extends $FunctionalProvider<List<String>, List<String>, List<String>>
    with $Provider<List<String>> {
  /// Only a fresh download adds one: `geoip.dat` is published whole. Empty where
  /// nothing is installed at all.
  GeoCountriesAwaitedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoCountriesAwaitedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoCountriesAwaitedHash();

  @$internal
  @override
  $ProviderElement<List<String>> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  List<String> create(Ref ref) {
    return geoCountriesAwaited(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$geoCountriesAwaitedHash() =>
    r'18c197316216c73269bdad4459582bd8e984b1e3';

/// What a category of the device's own table holds, null where there is no
/// table to read. Read again with each set installed.

@ProviderFor(geoCategoryEntries)
final geoCategoryEntriesProvider = GeoCategoryEntriesFamily._();

/// What a category of the device's own table holds, null where there is no
/// table to read. Read again with each set installed.

final class GeoCategoryEntriesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<GeoSiteEntry>?>,
          List<GeoSiteEntry>?,
          FutureOr<List<GeoSiteEntry>?>
        >
    with
        $FutureModifier<List<GeoSiteEntry>?>,
        $FutureProvider<List<GeoSiteEntry>?> {
  /// What a category of the device's own table holds, null where there is no
  /// table to read. Read again with each set installed.
  GeoCategoryEntriesProvider._({
    required GeoCategoryEntriesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'geoCategoryEntriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$geoCategoryEntriesHash();

  @override
  String toString() {
    return r'geoCategoryEntriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<GeoSiteEntry>?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<GeoSiteEntry>?> create(Ref ref) {
    final argument = this.argument as String;
    return geoCategoryEntries(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is GeoCategoryEntriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$geoCategoryEntriesHash() =>
    r'858634d3f2ff44ca77e2bd3a74d0b19bda71872d';

/// What a category of the device's own table holds, null where there is no
/// table to read. Read again with each set installed.

final class GeoCategoryEntriesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<GeoSiteEntry>?>, String> {
  GeoCategoryEntriesFamily._()
    : super(
        retry: null,
        name: r'geoCategoryEntriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// What a category of the device's own table holds, null where there is no
  /// table to read. Read again with each set installed.

  GeoCategoryEntriesProvider call(String code) =>
      GeoCategoryEntriesProvider._(argument: code, from: this);

  @override
  String toString() => r'geoCategoryEntriesProvider';
}

/// Its own provider: it changes with every chunk, and only the bar rebuilds.

@ProviderFor(GeoDownloadProgress)
final geoDownloadProgressProvider = GeoDownloadProgressProvider._();

/// Its own provider: it changes with every chunk, and only the bar rebuilds.
final class GeoDownloadProgressProvider
    extends
        $NotifierProvider<GeoDownloadProgress, ({int received, int total})> {
  /// Its own provider: it changes with every chunk, and only the bar rebuilds.
  GeoDownloadProgressProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoDownloadProgressProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoDownloadProgressHash();

  @$internal
  @override
  GeoDownloadProgress create() => GeoDownloadProgress();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(({int received, int total}) value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<({int received, int total})>(value),
    );
  }
}

String _$geoDownloadProgressHash() =>
    r'db72f7786c6570ba6496d44f4a10a717324aa04b';

/// Its own provider: it changes with every chunk, and only the bar rebuilds.

abstract class _$GeoDownloadProgress
    extends $Notifier<({int received, int total})> {
  ({int received, int total}) build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<({int received, int total}), ({int received, int total})>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                ({int received, int total}),
                ({int received, int total})
              >,
              ({int received, int total}),
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(GeoTablesController)
final geoTablesControllerProvider = GeoTablesControllerProvider._();

final class GeoTablesControllerProvider
    extends $NotifierProvider<GeoTablesController, GeoTablesState> {
  GeoTablesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoTablesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoTablesControllerHash();

  @$internal
  @override
  GeoTablesController create() => GeoTablesController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GeoTablesState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GeoTablesState>(value),
    );
  }
}

String _$geoTablesControllerHash() =>
    r'9172fac5928b7c1dcbaaa7c8416bcd9d442e0e54';

abstract class _$GeoTablesController extends $Notifier<GeoTablesState> {
  GeoTablesState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<GeoTablesState, GeoTablesState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<GeoTablesState, GeoTablesState>,
              GeoTablesState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
