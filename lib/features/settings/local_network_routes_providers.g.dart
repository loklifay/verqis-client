// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'local_network_routes_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// As the service last named them, empty where it names none.

@ProviderFor(UnreachableGatewaysController)
final unreachableGatewaysControllerProvider =
    UnreachableGatewaysControllerProvider._();

/// As the service last named them, empty where it names none.
final class UnreachableGatewaysControllerProvider
    extends
        $NotifierProvider<
          UnreachableGatewaysController,
          List<LocalNetworkRoute>
        > {
  /// As the service last named them, empty where it names none.
  UnreachableGatewaysControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'unreachableGatewaysControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$unreachableGatewaysControllerHash();

  @$internal
  @override
  UnreachableGatewaysController create() => UnreachableGatewaysController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<LocalNetworkRoute> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<LocalNetworkRoute>>(value),
    );
  }
}

String _$unreachableGatewaysControllerHash() =>
    r'f36b0f09a5f666ee9e4974a1f1a231f1a6c77eab';

/// As the service last named them, empty where it names none.

abstract class _$UnreachableGatewaysController
    extends $Notifier<List<LocalNetworkRoute>> {
  List<LocalNetworkRoute> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<List<LocalNetworkRoute>, List<LocalNetworkRoute>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<LocalNetworkRoute>, List<LocalNetworkRoute>>,
              List<LocalNetworkRoute>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether the live session's interface still routes the local networks it
/// was built for, as the service last said.

@ProviderFor(LocalNetworksBehindController)
final localNetworksBehindControllerProvider =
    LocalNetworksBehindControllerProvider._();

/// Whether the live session's interface still routes the local networks it
/// was built for, as the service last said.
final class LocalNetworksBehindControllerProvider
    extends $NotifierProvider<LocalNetworksBehindController, bool> {
  /// Whether the live session's interface still routes the local networks it
  /// was built for, as the service last said.
  LocalNetworksBehindControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'localNetworksBehindControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$localNetworksBehindControllerHash();

  @$internal
  @override
  LocalNetworksBehindController create() => LocalNetworksBehindController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$localNetworksBehindControllerHash() =>
    r'9af3d5e0eb9d2138a32e2574807bbf83dc5cc9de';

/// Whether the live session's interface still routes the local networks it
/// was built for, as the service last said.

abstract class _$LocalNetworksBehindController extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
