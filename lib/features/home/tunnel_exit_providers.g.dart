// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tunnel_exit_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Wired at the composition root only: a widget test that raises a tunnel
/// must not dial a server.

@ProviderFor(exitProbe)
final exitProbeProvider = ExitProbeProvider._();

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not dial a server.

final class ExitProbeProvider
    extends $FunctionalProvider<ExitProbe?, ExitProbe?, ExitProbe?>
    with $Provider<ExitProbe?> {
  /// Wired at the composition root only: a widget test that raises a tunnel
  /// must not dial a server.
  ExitProbeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'exitProbeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$exitProbeHash();

  @$internal
  @override
  $ProviderElement<ExitProbe?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ExitProbe? create(Ref ref) {
    return exitProbe(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ExitProbe? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ExitProbe?>(value),
    );
  }
}

String _$exitProbeHash() => r'9233f99a354701fc8ec16c33e0fc7059be16498e';

/// Asked of the server once a session. Null with no tunnel, no answer yet, a
/// session without a server, or the proxy mode.

@ProviderFor(tunnelExit)
final tunnelExitProvider = TunnelExitProvider._();

/// Asked of the server once a session. Null with no tunnel, no answer yet, a
/// session without a server, or the proxy mode.

final class TunnelExitProvider
    extends
        $FunctionalProvider<
          AsyncValue<TunnelExit?>,
          TunnelExit?,
          FutureOr<TunnelExit?>
        >
    with $FutureModifier<TunnelExit?>, $FutureProvider<TunnelExit?> {
  /// Asked of the server once a session. Null with no tunnel, no answer yet, a
  /// session without a server, or the proxy mode.
  TunnelExitProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelExitProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelExitHash();

  @$internal
  @override
  $FutureProviderElement<TunnelExit?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<TunnelExit?> create(Ref ref) {
    return tunnelExit(ref);
  }
}

String _$tunnelExitHash() => r'c649bb5664a62740f7db3566cd369b5021334667';
