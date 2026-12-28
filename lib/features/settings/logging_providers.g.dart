// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'logging_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The source the log screen opens on, kept for the session.

@ProviderFor(LogSourceController)
final logSourceControllerProvider = LogSourceControllerProvider._();

/// The source the log screen opens on, kept for the session.
final class LogSourceControllerProvider
    extends $NotifierProvider<LogSourceController, LogSource> {
  /// The source the log screen opens on, kept for the session.
  LogSourceControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'logSourceControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$logSourceControllerHash();

  @$internal
  @override
  LogSourceController create() => LogSourceController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LogSource value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LogSource>(value),
    );
  }
}

String _$logSourceControllerHash() =>
    r'11d446abe6f9e66218ddbcb9b54babf57ce6a95d';

/// The source the log screen opens on, kept for the session.

abstract class _$LogSourceController extends $Notifier<LogSource> {
  LogSource build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<LogSource, LogSource>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<LogSource, LogSource>,
              LogSource,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The size of the tunnel's own file as last read: measuring it means reading
/// the whole file, which only the log screen does.

@ProviderFor(TunnelLogBytes)
final tunnelLogBytesProvider = TunnelLogBytesProvider._();

/// The size of the tunnel's own file as last read: measuring it means reading
/// the whole file, which only the log screen does.
final class TunnelLogBytesProvider
    extends $NotifierProvider<TunnelLogBytes, int?> {
  /// The size of the tunnel's own file as last read: measuring it means reading
  /// the whole file, which only the log screen does.
  TunnelLogBytesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelLogBytesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelLogBytesHash();

  @$internal
  @override
  TunnelLogBytes create() => TunnelLogBytes();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int?>(value),
    );
  }
}

String _$tunnelLogBytesHash() => r'504c34b39542f21e002a18fa37552e4e278251e1';

/// The size of the tunnel's own file as last read: measuring it means reading
/// the whole file, which only the log screen does.

abstract class _$TunnelLogBytes extends $Notifier<int?> {
  int? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int?, int?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int?, int?>,
              int?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
