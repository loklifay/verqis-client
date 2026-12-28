// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'route_check_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept alive: the network check reads it from a controller that is.

@ProviderFor(routeExplainer)
final routeExplainerProvider = RouteExplainerProvider._();

/// Kept alive: the network check reads it from a controller that is.

final class RouteExplainerProvider
    extends $FunctionalProvider<RouteExplainer, RouteExplainer, RouteExplainer>
    with $Provider<RouteExplainer> {
  /// Kept alive: the network check reads it from a controller that is.
  RouteExplainerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'routeExplainerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$routeExplainerHash();

  @$internal
  @override
  $ProviderElement<RouteExplainer> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  RouteExplainer create(Ref ref) {
    return routeExplainer(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RouteExplainer value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RouteExplainer>(value),
    );
  }
}

String _$routeExplainerHash() => r'c1eaa8cf2cc6222b3659faa8384e552543f2a515';

/// Asks the session's first resolver through the tunnel against the network's.
/// Null where no session names its resolver or the engine cannot ask.

@ProviderFor(resolverComparer)
final resolverComparerProvider = ResolverComparerProvider._();

/// Asks the session's first resolver through the tunnel against the network's.
/// Null where no session names its resolver or the engine cannot ask.

final class ResolverComparerProvider
    extends
        $FunctionalProvider<
          ResolverComparer,
          ResolverComparer,
          ResolverComparer
        >
    with $Provider<ResolverComparer> {
  /// Asks the session's first resolver through the tunnel against the network's.
  /// Null where no session names its resolver or the engine cannot ask.
  ResolverComparerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resolverComparerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resolverComparerHash();

  @$internal
  @override
  $ProviderElement<ResolverComparer> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ResolverComparer create(Ref ref) {
    return resolverComparer(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ResolverComparer value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ResolverComparer>(value),
    );
  }
}

String _$resolverComparerHash() => r'5e008c6d57a19c06987bb318bc974fff72dd45f2';
