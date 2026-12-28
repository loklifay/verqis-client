// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'local_network_access.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Re-asked on resume: the permission can be given in system settings.

@ProviderFor(localNetworkGranted)
final localNetworkGrantedProvider = LocalNetworkGrantedProvider._();

/// Re-asked on resume: the permission can be given in system settings.

final class LocalNetworkGrantedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Re-asked on resume: the permission can be given in system settings.
  LocalNetworkGrantedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'localNetworkGrantedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$localNetworkGrantedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return localNetworkGranted(ref);
  }
}

String _$localNetworkGrantedHash() =>
    r'8b045ce336459cbbcd664dc3a4e608cddb443ae4';
