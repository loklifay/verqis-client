// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'port_reachability.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(portProbe)
final portProbeProvider = PortProbeProvider._();

final class PortProbeProvider
    extends $FunctionalProvider<PortProbe, PortProbe, PortProbe>
    with $Provider<PortProbe> {
  PortProbeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'portProbeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$portProbeHash();

  @$internal
  @override
  $ProviderElement<PortProbe> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PortProbe create(Ref ref) {
    return portProbe(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PortProbe value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PortProbe>(value),
    );
  }
}

String _$portProbeHash() => r'03bc6cac22260fc29b4aee4d69080f956dfdaf4a';
