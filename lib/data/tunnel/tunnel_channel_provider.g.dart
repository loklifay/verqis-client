// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tunnel_channel_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(tunnelChannel)
final tunnelChannelProvider = TunnelChannelProvider._();

final class TunnelChannelProvider
    extends $FunctionalProvider<TunnelChannel, TunnelChannel, TunnelChannel>
    with $Provider<TunnelChannel> {
  TunnelChannelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelChannelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelChannelHash();

  @$internal
  @override
  $ProviderElement<TunnelChannel> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TunnelChannel create(Ref ref) {
    return tunnelChannel(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TunnelChannel value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TunnelChannel>(value),
    );
  }
}

String _$tunnelChannelHash() => r'26ac76d223142065b52bef1a4455000eac7b69d1';
