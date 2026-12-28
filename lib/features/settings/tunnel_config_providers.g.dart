// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tunnel_config_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null with no server. The live tunnel's own document wins: the two differ
/// exactly when a setting changed without a reconnect.

@ProviderFor(shownTunnelConfig)
final shownTunnelConfigProvider = ShownTunnelConfigProvider._();

/// Null with no server. The live tunnel's own document wins: the two differ
/// exactly when a setting changed without a reconnect.

final class ShownTunnelConfigProvider
    extends
        $FunctionalProvider<
          AsyncValue<ShownTunnelConfig?>,
          ShownTunnelConfig?,
          FutureOr<ShownTunnelConfig?>
        >
    with
        $FutureModifier<ShownTunnelConfig?>,
        $FutureProvider<ShownTunnelConfig?> {
  /// Null with no server. The live tunnel's own document wins: the two differ
  /// exactly when a setting changed without a reconnect.
  ShownTunnelConfigProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'shownTunnelConfigProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$shownTunnelConfigHash();

  @$internal
  @override
  $FutureProviderElement<ShownTunnelConfig?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ShownTunnelConfig?> create(Ref ref) {
    return shownTunnelConfig(ref);
  }
}

String _$shownTunnelConfigHash() => r'78b3e5cdc67e0ad1bd81e4eebfccd368b0ca9402';
