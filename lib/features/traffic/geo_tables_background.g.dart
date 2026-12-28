// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'geo_tables_background.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null where nothing ticks, so a widget test holds no hourly timer.

@ProviderFor(geoBackgroundTickInterval)
final geoBackgroundTickIntervalProvider = GeoBackgroundTickIntervalProvider._();

/// Null where nothing ticks, so a widget test holds no hourly timer.

final class GeoBackgroundTickIntervalProvider
    extends $FunctionalProvider<Duration?, Duration?, Duration?>
    with $Provider<Duration?> {
  /// Null where nothing ticks, so a widget test holds no hourly timer.
  GeoBackgroundTickIntervalProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoBackgroundTickIntervalProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoBackgroundTickIntervalHash();

  @$internal
  @override
  $ProviderElement<Duration?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration? create(Ref ref) {
    return geoBackgroundTickInterval(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration?>(value),
    );
  }
}

String _$geoBackgroundTickIntervalHash() =>
    r'3026647904525597554488b3ae079163706e5be6';

/// Updates installed tables while the application runs: on start, on return to
/// the screen and on a tick. A sleeping phone is not woken for it.

@ProviderFor(GeoTablesBackground)
final geoTablesBackgroundProvider = GeoTablesBackgroundProvider._();

/// Updates installed tables while the application runs: on start, on return to
/// the screen and on a tick. A sleeping phone is not woken for it.
final class GeoTablesBackgroundProvider
    extends $NotifierProvider<GeoTablesBackground, GeoBackgroundState> {
  /// Updates installed tables while the application runs: on start, on return to
  /// the screen and on a tick. A sleeping phone is not woken for it.
  GeoTablesBackgroundProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'geoTablesBackgroundProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$geoTablesBackgroundHash();

  @$internal
  @override
  GeoTablesBackground create() => GeoTablesBackground();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GeoBackgroundState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GeoBackgroundState>(value),
    );
  }
}

String _$geoTablesBackgroundHash() =>
    r'9713b0acb94383e98fe7f3756ebf3208f50a3b28';

/// Updates installed tables while the application runs: on start, on return to
/// the screen and on a tick. A sleeping phone is not woken for it.

abstract class _$GeoTablesBackground extends $Notifier<GeoBackgroundState> {
  GeoBackgroundState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<GeoBackgroundState, GeoBackgroundState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<GeoBackgroundState, GeoBackgroundState>,
              GeoBackgroundState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
