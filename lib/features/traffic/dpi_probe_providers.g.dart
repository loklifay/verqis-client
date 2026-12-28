// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'dpi_probe_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Replaced in tests, which must not open connections.

@ProviderFor(dpiProbeChannel)
final dpiProbeChannelProvider = DpiProbeChannelProvider._();

/// Replaced in tests, which must not open connections.

final class DpiProbeChannelProvider
    extends $FunctionalProvider<DpiProbe, DpiProbe, DpiProbe>
    with $Provider<DpiProbe> {
  /// Replaced in tests, which must not open connections.
  DpiProbeChannelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiProbeChannelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiProbeChannelHash();

  @$internal
  @override
  $ProviderElement<DpiProbe> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  DpiProbe create(Ref ref) {
    return dpiProbeChannel(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiProbe value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiProbe>(value),
    );
  }
}

String _$dpiProbeChannelHash() => r'421bc538d0ff0cd0dbaac929a86164af3467717f';

/// Runs beside a session too: both engines tie the probe's sockets to the
/// physical network, so the tunnel is not what is measured.

@ProviderFor(DpiProbeController)
final dpiProbeControllerProvider = DpiProbeControllerProvider._();

/// Runs beside a session too: both engines tie the probe's sockets to the
/// physical network, so the tunnel is not what is measured.
final class DpiProbeControllerProvider
    extends $NotifierProvider<DpiProbeController, DpiProbeState> {
  /// Runs beside a session too: both engines tie the probe's sockets to the
  /// physical network, so the tunnel is not what is measured.
  DpiProbeControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dpiProbeControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dpiProbeControllerHash();

  @$internal
  @override
  DpiProbeController create() => DpiProbeController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DpiProbeState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DpiProbeState>(value),
    );
  }
}

String _$dpiProbeControllerHash() =>
    r'7df0a29b648621a9a1ca28c1e5deb04d0eb223e5';

/// Runs beside a session too: both engines tie the probe's sockets to the
/// physical network, so the tunnel is not what is measured.

abstract class _$DpiProbeController extends $Notifier<DpiProbeState> {
  DpiProbeState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DpiProbeState, DpiProbeState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DpiProbeState, DpiProbeState>,
              DpiProbeState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
