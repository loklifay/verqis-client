// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'provider_geo_tables_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(providerGeoTablesStore)
final providerGeoTablesStoreProvider = ProviderGeoTablesStoreProvider._();

final class ProviderGeoTablesStoreProvider
    extends
        $FunctionalProvider<
          ProviderGeoTablesStore,
          ProviderGeoTablesStore,
          ProviderGeoTablesStore
        >
    with $Provider<ProviderGeoTablesStore> {
  ProviderGeoTablesStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'providerGeoTablesStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$providerGeoTablesStoreHash();

  @$internal
  @override
  $ProviderElement<ProviderGeoTablesStore> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ProviderGeoTablesStore create(Ref ref) {
    return providerGeoTablesStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProviderGeoTablesStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProviderGeoTablesStore>(value),
    );
  }
}

String _$providerGeoTablesStoreHash() =>
    r'64d3721675f1d0e1d4326ba9f4d5c45cbe9b656f';

/// A seam, so tests need no network.

@ProviderFor(providerTableFetch)
final providerTableFetchProvider = ProviderTableFetchProvider._();

/// A seam, so tests need no network.

final class ProviderTableFetchProvider
    extends
        $FunctionalProvider<
          ProviderTableFetch,
          ProviderTableFetch,
          ProviderTableFetch
        >
    with $Provider<ProviderTableFetch> {
  /// A seam, so tests need no network.
  ProviderTableFetchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'providerTableFetchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$providerTableFetchHash();

  @$internal
  @override
  $ProviderElement<ProviderTableFetch> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ProviderTableFetch create(Ref ref) {
    return providerTableFetch(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProviderTableFetch value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProviderTableFetch>(value),
    );
  }
}

String _$providerTableFetchHash() =>
    r'5170ed56b15dc029e5813f0144b882db4340672c';

/// The largest cut table a set may name, null where no service takes it.

@ProviderFor(providerTableServiceCeiling)
final providerTableServiceCeilingProvider =
    ProviderTableServiceCeilingProvider._();

/// The largest cut table a set may name, null where no service takes it.

final class ProviderTableServiceCeilingProvider
    extends $FunctionalProvider<int?, int?, int?>
    with $Provider<int?> {
  /// The largest cut table a set may name, null where no service takes it.
  ProviderTableServiceCeilingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'providerTableServiceCeilingProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$providerTableServiceCeilingHash();

  @$internal
  @override
  $ProviderElement<int?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  int? create(Ref ref) {
    return providerTableServiceCeiling(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int?>(value),
    );
  }
}

String _$providerTableServiceCeilingHash() =>
    r'5cb3205243890188258e477176584bc64282a7e1';

/// What the running session's config names, so every upkeep asks for it
/// without writing the config out again.

@ProviderFor(runningSessionFiles)
final runningSessionFilesProvider = RunningSessionFilesProvider._();

/// What the running session's config names, so every upkeep asks for it
/// without writing the config out again.

final class RunningSessionFilesProvider
    extends $FunctionalProvider<SessionFiles, SessionFiles, SessionFiles>
    with $Provider<SessionFiles> {
  /// What the running session's config names, so every upkeep asks for it
  /// without writing the config out again.
  RunningSessionFilesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'runningSessionFilesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$runningSessionFilesHash();

  @$internal
  @override
  $ProviderElement<SessionFiles> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SessionFiles create(Ref ref) {
    return runningSessionFiles(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SessionFiles value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SessionFiles>(value),
    );
  }
}

String _$runningSessionFilesHash() =>
    r'52e63ac36ab1c216fa54bc1fcf2a3e8d985c14dc';

/// The providers' own tables: each arrives before its version is offered, a
/// missing one is fetched again, and one nothing names is dropped, here and in
/// the desktop service. The state counts the tables that reached this device.

@ProviderFor(ProviderGeoTablesController)
final providerGeoTablesControllerProvider =
    ProviderGeoTablesControllerProvider._();

/// The providers' own tables: each arrives before its version is offered, a
/// missing one is fetched again, and one nothing names is dropped, here and in
/// the desktop service. The state counts the tables that reached this device.
final class ProviderGeoTablesControllerProvider
    extends $NotifierProvider<ProviderGeoTablesController, int> {
  /// The providers' own tables: each arrives before its version is offered, a
  /// missing one is fetched again, and one nothing names is dropped, here and in
  /// the desktop service. The state counts the tables that reached this device.
  ProviderGeoTablesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'providerGeoTablesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$providerGeoTablesControllerHash();

  @$internal
  @override
  ProviderGeoTablesController create() => ProviderGeoTablesController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$providerGeoTablesControllerHash() =>
    r'ff1210462a8303227cda714e9ec1b47076d874fb';

/// The providers' own tables: each arrives before its version is offered, a
/// missing one is fetched again, and one nothing names is dropped, here and in
/// the desktop service. The state counts the tables that reached this device.

abstract class _$ProviderGeoTablesController extends $Notifier<int> {
  int build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int, int>,
              int,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
