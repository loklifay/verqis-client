// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_monitor_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Not kept alive: the Android source holds the zero its readings count from,
/// and the service stops counting once nobody asks.

@ProviderFor(appTrafficSource)
final appTrafficSourceProvider = AppTrafficSourceProvider._();

/// Not kept alive: the Android source holds the zero its readings count from,
/// and the service stops counting once nobody asks.

final class AppTrafficSourceProvider
    extends
        $FunctionalProvider<
          AppTrafficSource,
          AppTrafficSource,
          AppTrafficSource
        >
    with $Provider<AppTrafficSource> {
  /// Not kept alive: the Android source holds the zero its readings count from,
  /// and the service stops counting once nobody asks.
  AppTrafficSourceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appTrafficSourceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appTrafficSourceHash();

  @$internal
  @override
  $ProviderElement<AppTrafficSource> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AppTrafficSource create(Ref ref) {
    return appTrafficSource(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppTrafficSource value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppTrafficSource>(value),
    );
  }
}

String _$appTrafficSourceHash() => r'c5ab1a36a407e11b09a54a2a05cc36b9b99584f8';

/// Reads while the screen watches it and is in sight, each reading at least
/// [AppTrafficSource.period] after the end of the one before.

@ProviderFor(AppMonitor)
final appMonitorProvider = AppMonitorProvider._();

/// Reads while the screen watches it and is in sight, each reading at least
/// [AppTrafficSource.period] after the end of the one before.
final class AppMonitorProvider
    extends $NotifierProvider<AppMonitor, AppMonitorState> {
  /// Reads while the screen watches it and is in sight, each reading at least
  /// [AppTrafficSource.period] after the end of the one before.
  AppMonitorProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appMonitorProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appMonitorHash();

  @$internal
  @override
  AppMonitor create() => AppMonitor();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppMonitorState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppMonitorState>(value),
    );
  }
}

String _$appMonitorHash() => r'fef07180958d4c219bc932ede9eb412bf7404386';

/// Reads while the screen watches it and is in sight, each reading at least
/// [AppTrafficSource.period] after the end of the one before.

abstract class _$AppMonitor extends $Notifier<AppMonitorState> {
  AppMonitorState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppMonitorState, AppMonitorState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppMonitorState, AppMonitorState>,
              AppMonitorState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// A uid no installed package carries — the system's own, tethering, a
/// removed app — has nothing the list could name, and is left out.

@ProviderFor(monitoredApps)
final monitoredAppsProvider = MonitoredAppsProvider._();

/// A uid no installed package carries — the system's own, tethering, a
/// removed app — has nothing the list could name, and is left out.

final class MonitoredAppsProvider
    extends
        $FunctionalProvider<
          List<MonitoredApp>,
          List<MonitoredApp>,
          List<MonitoredApp>
        >
    with $Provider<List<MonitoredApp>> {
  /// A uid no installed package carries — the system's own, tethering, a
  /// removed app — has nothing the list could name, and is left out.
  MonitoredAppsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'monitoredAppsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$monitoredAppsHash();

  @$internal
  @override
  $ProviderElement<List<MonitoredApp>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  List<MonitoredApp> create(Ref ref) {
    return monitoredApps(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<MonitoredApp> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<MonitoredApp>>(value),
    );
  }
}

String _$monitoredAppsHash() => r'4ca5e15fbd5bf4bd7f379f8c72313b1ef33165dc';

/// Asks nobody for access: a list that needs a permission granted elsewhere
/// shows no figures rather than a prompt.

@ProviderFor(appUsage)
final appUsageProvider = AppUsageProvider._();

/// Asks nobody for access: a list that needs a permission granted elsewhere
/// shows no figures rather than a prompt.

final class AppUsageProvider
    extends
        $FunctionalProvider<AsyncValue<AppUsage>, AppUsage, FutureOr<AppUsage>>
    with $FutureModifier<AppUsage>, $FutureProvider<AppUsage> {
  /// Asks nobody for access: a list that needs a permission granted elsewhere
  /// shows no figures rather than a prompt.
  AppUsageProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appUsageProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appUsageHash();

  @$internal
  @override
  $FutureProviderElement<AppUsage> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<AppUsage> create(Ref ref) {
    return appUsage(ref);
  }
}

String _$appUsageHash() => r'bb21d32da2754e9f4e2c3b90f0edf0d8fb49f546';

/// The [representativeOf] of each uid, chosen when the installed list changes
/// rather than at every reading of the counters.

@ProviderFor(uidRepresentatives)
final uidRepresentativesProvider = UidRepresentativesProvider._();

/// The [representativeOf] of each uid, chosen when the installed list changes
/// rather than at every reading of the counters.

final class UidRepresentativesProvider
    extends
        $FunctionalProvider<
          Map<int, InstalledApp>,
          Map<int, InstalledApp>,
          Map<int, InstalledApp>
        >
    with $Provider<Map<int, InstalledApp>> {
  /// The [representativeOf] of each uid, chosen when the installed list changes
  /// rather than at every reading of the counters.
  UidRepresentativesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'uidRepresentativesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$uidRepresentativesHash();

  @$internal
  @override
  $ProviderElement<Map<int, InstalledApp>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Map<int, InstalledApp> create(Ref ref) {
    return uidRepresentatives(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<int, InstalledApp> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<int, InstalledApp>>(value),
    );
  }
}

String _$uidRepresentativesHash() =>
    r'6e7592144d89044453f9c8870c44bced386916e7';
