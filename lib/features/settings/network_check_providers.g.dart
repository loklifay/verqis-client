// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'network_check_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept in memory until the application closes, so a later snapshot carries
/// it.

@ProviderFor(NetworkCheckController)
final networkCheckControllerProvider = NetworkCheckControllerProvider._();

/// Kept in memory until the application closes, so a later snapshot carries
/// it.
final class NetworkCheckControllerProvider
    extends $NotifierProvider<NetworkCheckController, NetworkCheck?> {
  /// Kept in memory until the application closes, so a later snapshot carries
  /// it.
  NetworkCheckControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkCheckControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkCheckControllerHash();

  @$internal
  @override
  NetworkCheckController create() => NetworkCheckController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NetworkCheck? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NetworkCheck?>(value),
    );
  }
}

String _$networkCheckControllerHash() =>
    r'e7ef19dbabf9ec7f42c45ce8b64d9bfa134f2067';

/// Kept in memory until the application closes, so a later snapshot carries
/// it.

abstract class _$NetworkCheckController extends $Notifier<NetworkCheck?> {
  NetworkCheck? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<NetworkCheck?, NetworkCheck?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<NetworkCheck?, NetworkCheck?>,
              NetworkCheck?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
