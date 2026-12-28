// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'liveness_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(probeRunner)
final probeRunnerProvider = ProbeRunnerProvider._();

final class ProbeRunnerProvider
    extends $FunctionalProvider<ProbeRunner, ProbeRunner, ProbeRunner>
    with $Provider<ProbeRunner> {
  ProbeRunnerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'probeRunnerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$probeRunnerHash();

  @$internal
  @override
  $ProviderElement<ProbeRunner> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ProbeRunner create(Ref ref) {
    return probeRunner(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProbeRunner value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProbeRunner>(value),
    );
  }
}

String _$probeRunnerHash() => r'd1b46daa2b6687d15cd644e884472181610a687e';

@ProviderFor(xrayProbeWidth)
final xrayProbeWidthProvider = XrayProbeWidthProvider._();

final class XrayProbeWidthProvider extends $FunctionalProvider<int, int, int>
    with $Provider<int> {
  XrayProbeWidthProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'xrayProbeWidthProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$xrayProbeWidthHash();

  @$internal
  @override
  $ProviderElement<int> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  int create(Ref ref) {
    return xrayProbeWidth(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$xrayProbeWidthHash() => r'aaa696bc2d23f4eb3be44f7a78a27d3c59986c17';

/// Up to [xrayProbeBatch] documents a call, one answer each. XDRIVE ones go
/// in a call of their own, so a silent neighbour is not waited for as long.

@ProviderFor(xrayProbeRunner)
final xrayProbeRunnerProvider = XrayProbeRunnerProvider._();

/// Up to [xrayProbeBatch] documents a call, one answer each. XDRIVE ones go
/// in a call of their own, so a silent neighbour is not waited for as long.

final class XrayProbeRunnerProvider
    extends
        $FunctionalProvider<XrayProbeRunner, XrayProbeRunner, XrayProbeRunner>
    with $Provider<XrayProbeRunner> {
  /// Up to [xrayProbeBatch] documents a call, one answer each. XDRIVE ones go
  /// in a call of their own, so a silent neighbour is not waited for as long.
  XrayProbeRunnerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'xrayProbeRunnerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$xrayProbeRunnerHash();

  @$internal
  @override
  $ProviderElement<XrayProbeRunner> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  XrayProbeRunner create(Ref ref) {
    return xrayProbeRunner(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(XrayProbeRunner value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<XrayProbeRunner>(value),
    );
  }
}

String _$xrayProbeRunnerHash() => r'9a18e4a7aefc3c65f5889559919dd6a1e1804a1a';

@ProviderFor(ServerLivenessController)
final serverLivenessControllerProvider = ServerLivenessControllerProvider._();

final class ServerLivenessControllerProvider
    extends $NotifierProvider<ServerLivenessController, LivenessState> {
  ServerLivenessControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverLivenessControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverLivenessControllerHash();

  @$internal
  @override
  ServerLivenessController create() => ServerLivenessController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LivenessState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LivenessState>(value),
    );
  }
}

String _$serverLivenessControllerHash() =>
    r'b036190e772a4832dcfcfe4d030346a680d22096';

abstract class _$ServerLivenessController extends $Notifier<LivenessState> {
  LivenessState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<LivenessState, LivenessState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<LivenessState, LivenessState>,
              LivenessState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
