// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'geo_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(geoTablesStore)
final geoTablesStoreProvider = GeoTablesStoreProvider._();

final class GeoTablesStoreProvider
    extends $FunctionalProvider<GeoTablesStore, GeoTablesStore, GeoTablesStore>
    with $Provider<GeoTablesStore> {
  GeoTablesStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoTablesStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoTablesStoreHash();

  @$internal
  @override
  $ProviderElement<GeoTablesStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  GeoTablesStore create(Ref ref) {
    return geoTablesStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GeoTablesStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GeoTablesStore>(value),
    );
  }
}

String _$geoTablesStoreHash() => r'd8b5686d9bfc89ac4e31dfd761cc6eb53cc83a37';

@ProviderFor(geoTablesDownloader)
final geoTablesDownloaderProvider = GeoTablesDownloaderProvider._();

final class GeoTablesDownloaderProvider
    extends
        $FunctionalProvider<
          GeoTablesDownloader,
          GeoTablesDownloader,
          GeoTablesDownloader
        >
    with $Provider<GeoTablesDownloader> {
  GeoTablesDownloaderProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoTablesDownloaderProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoTablesDownloaderHash();

  @$internal
  @override
  $ProviderElement<GeoTablesDownloader> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  GeoTablesDownloader create(Ref ref) {
    return geoTablesDownloader(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GeoTablesDownloader value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GeoTablesDownloader>(value),
    );
  }
}

String _$geoTablesDownloaderHash() =>
    r'a9a9e7d1492ba227c623c09b3812d96cd7a2f239';

/// Null where the engines read the device's own directory.

@ProviderFor(serviceGeoTables)
final serviceGeoTablesProvider = ServiceGeoTablesProvider._();

/// Null where the engines read the device's own directory.

final class ServiceGeoTablesProvider
    extends
        $FunctionalProvider<
          ServiceGeoTables?,
          ServiceGeoTables?,
          ServiceGeoTables?
        >
    with $Provider<ServiceGeoTables?> {
  /// Null where the engines read the device's own directory.
  ServiceGeoTablesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceGeoTablesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceGeoTablesHash();

  @$internal
  @override
  $ProviderElement<ServiceGeoTables?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ServiceGeoTables? create(Ref ref) {
    return serviceGeoTables(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServiceGeoTables? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServiceGeoTables?>(value),
    );
  }
}

String _$serviceGeoTablesHash() => r'd190665786e104889544e6c342b3baa80d6fb02c';

/// `private` is always included: 240 bytes, and imported XRay documents name
/// it.

@ProviderFor(GeoCountries)
final geoCountriesProvider = GeoCountriesProvider._();

/// `private` is always included: 240 bytes, and imported XRay documents name
/// it.
final class GeoCountriesProvider
    extends $NotifierProvider<GeoCountries, List<String>> {
  /// `private` is always included: 240 bytes, and imported XRay documents name
  /// it.
  GeoCountriesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoCountriesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoCountriesHash();

  @$internal
  @override
  GeoCountries create() => GeoCountries();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$geoCountriesHash() => r'560d6f9a61ebb3ca6e7d5dc1412e954a2ba43d11';

/// `private` is always included: 240 bytes, and imported XRay documents name
/// it.

abstract class _$GeoCountries extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Off by default: a download of 24 MB nobody asked for.

@ProviderFor(GeoBackgroundUpdate)
final geoBackgroundUpdateProvider = GeoBackgroundUpdateProvider._();

/// Off by default: a download of 24 MB nobody asked for.
final class GeoBackgroundUpdateProvider
    extends $NotifierProvider<GeoBackgroundUpdate, bool> {
  /// Off by default: a download of 24 MB nobody asked for.
  GeoBackgroundUpdateProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoBackgroundUpdateProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoBackgroundUpdateHash();

  @$internal
  @override
  GeoBackgroundUpdate create() => GeoBackgroundUpdate();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$geoBackgroundUpdateHash() =>
    r'9305d40f185551750766e4ae91823f51b0b9d46b';

/// Off by default: a download of 24 MB nobody asked for.

abstract class _$GeoBackgroundUpdate extends $Notifier<bool> {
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

@ProviderFor(InstalledGeoTables)
final installedGeoTablesProvider = InstalledGeoTablesProvider._();

final class InstalledGeoTablesProvider
    extends $AsyncNotifierProvider<InstalledGeoTables, GeoTablesManifest?> {
  InstalledGeoTablesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'installedGeoTablesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$installedGeoTablesHash();

  @$internal
  @override
  InstalledGeoTables create() => InstalledGeoTables();
}

String _$installedGeoTablesHash() =>
    r'633417d1cbebb18812458f920a1f54bfcb83519f';

abstract class _$InstalledGeoTables extends $AsyncNotifier<GeoTablesManifest?> {
  FutureOr<GeoTablesManifest?> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<GeoTablesManifest?>, GeoTablesManifest?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<GeoTablesManifest?>, GeoTablesManifest?>,
              AsyncValue<GeoTablesManifest?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(geoSets)
final geoSetsProvider = GeoSetsProvider._();

final class GeoSetsProvider
    extends $FunctionalProvider<AsyncValue<GeoSets>, GeoSets, FutureOr<GeoSets>>
    with $FutureModifier<GeoSets>, $FutureProvider<GeoSets> {
  GeoSetsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoSetsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoSetsHash();

  @$internal
  @override
  $FutureProviderElement<GeoSets> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<GeoSets> create(Ref ref) {
    return geoSets(ref);
  }
}

String _$geoSetsHash() => r'd7ea9c110a730aaf806c0158c07387e8b925a479';

/// False while not yet known.

@ProviderFor(geoTablesMissing)
final geoTablesMissingProvider = GeoTablesMissingProvider._();

/// False while not yet known.

final class GeoTablesMissingProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// False while not yet known.
  GeoTablesMissingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoTablesMissingProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoTablesMissingHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return geoTablesMissing(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$geoTablesMissingHash() => r'c2163e768e16585b3a1f564617d7204f77cc3c5e';
