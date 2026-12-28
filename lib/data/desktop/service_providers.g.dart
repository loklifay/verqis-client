// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'service_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(serviceClient)
final serviceClientProvider = ServiceClientProvider._();

final class ServiceClientProvider
    extends $FunctionalProvider<ServiceClient, ServiceClient, ServiceClient>
    with $Provider<ServiceClient> {
  ServiceClientProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceClientProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceClientHash();

  @$internal
  @override
  $ProviderElement<ServiceClient> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ServiceClient create(Ref ref) {
    return serviceClient(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServiceClient value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServiceClient>(value),
    );
  }
}

String _$serviceClientHash() => r'8c1a4b6bb0eaeba51c5ec69a8b673ae631254f9d';

/// Never emits where there is no service, so a watching widget draws nothing.

@ProviderFor(desktopServiceStatus)
final desktopServiceStatusProvider = DesktopServiceStatusProvider._();

/// Never emits where there is no service, so a watching widget draws nothing.

final class DesktopServiceStatusProvider
    extends
        $FunctionalProvider<
          AsyncValue<ServiceStatus>,
          ServiceStatus,
          Stream<ServiceStatus>
        >
    with $FutureModifier<ServiceStatus>, $StreamProvider<ServiceStatus> {
  /// Never emits where there is no service, so a watching widget draws nothing.
  DesktopServiceStatusProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'desktopServiceStatusProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$desktopServiceStatusHash();

  @$internal
  @override
  $StreamProviderElement<ServiceStatus> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<ServiceStatus> create(Ref ref) {
    return desktopServiceStatus(ref);
  }
}

String _$desktopServiceStatusHash() =>
    r'355e88fc26d55be5eaeacb31860400ba2f775ba5';

/// The engines of a phone come with the application, so they always can.

@ProviderFor(serviceMatchesCategories)
final serviceMatchesCategoriesProvider = ServiceMatchesCategoriesProvider._();

/// The engines of a phone come with the application, so they always can.

final class ServiceMatchesCategoriesProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// The engines of a phone come with the application, so they always can.
  ServiceMatchesCategoriesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceMatchesCategoriesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceMatchesCategoriesHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return serviceMatchesCategories(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$serviceMatchesCategoriesHash() =>
    r'3e5716533ace60a5c478b6f858404fd284638bb7';

@ProviderFor(serviceAsksNetworkResolver)
final serviceAsksNetworkResolverProvider =
    ServiceAsksNetworkResolverProvider._();

final class ServiceAsksNetworkResolverProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  ServiceAsksNetworkResolverProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceAsksNetworkResolverProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceAsksNetworkResolverHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return serviceAsksNetworkResolver(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$serviceAsksNetworkResolverHash() =>
    r'219ce7cc28963ab5b2eea8f59c8282967da162ba';

/// Never emits where there is no service.

@ProviderFor(serviceCallConnection)
final serviceCallConnectionProvider = ServiceCallConnectionProvider._();

/// Never emits where there is no service.

final class ServiceCallConnectionProvider
    extends $FunctionalProvider<AsyncValue<int>, int, Stream<int>>
    with $FutureModifier<int>, $StreamProvider<int> {
  /// Never emits where there is no service.
  ServiceCallConnectionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceCallConnectionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceCallConnectionHash();

  @$internal
  @override
  $StreamProviderElement<int> $createElement($ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<int> create(Ref ref) {
    return serviceCallConnection(ref);
  }
}

String _$serviceCallConnectionHash() =>
    r'81f966a432895e504e33f54f70464a5692a8bafc';

@ProviderFor(serviceRegistrationProbe)
final serviceRegistrationProbeProvider = ServiceRegistrationProbeProvider._();

final class ServiceRegistrationProbeProvider
    extends
        $FunctionalProvider<
          ServiceRegistrationProbe,
          ServiceRegistrationProbe,
          ServiceRegistrationProbe
        >
    with $Provider<ServiceRegistrationProbe> {
  ServiceRegistrationProbeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceRegistrationProbeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceRegistrationProbeHash();

  @$internal
  @override
  $ProviderElement<ServiceRegistrationProbe> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ServiceRegistrationProbe create(Ref ref) {
    return serviceRegistrationProbe(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServiceRegistrationProbe value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServiceRegistrationProbe>(value),
    );
  }
}

String _$serviceRegistrationProbeHash() =>
    r'63138dd165d7efd12781500da4471d74aaac392b';

/// Non-null when the service is installed but not answering, re-asked on every
/// status change.

@ProviderFor(desktopServiceStopped)
final desktopServiceStoppedProvider = DesktopServiceStoppedProvider._();

/// Non-null when the service is installed but not answering, re-asked on every
/// status change.

final class DesktopServiceStoppedProvider
    extends
        $FunctionalProvider<
          AsyncValue<ServiceRegistered?>,
          ServiceRegistered?,
          FutureOr<ServiceRegistered?>
        >
    with
        $FutureModifier<ServiceRegistered?>,
        $FutureProvider<ServiceRegistered?> {
  /// Non-null when the service is installed but not answering, re-asked on every
  /// status change.
  DesktopServiceStoppedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'desktopServiceStoppedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$desktopServiceStoppedHash();

  @$internal
  @override
  $FutureProviderElement<ServiceRegistered?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ServiceRegistered?> create(Ref ref) {
    return desktopServiceStopped(ref);
  }
}

String _$desktopServiceStoppedHash() =>
    r'd000a0a286d6371a83511ff0482c4ad4968a67e1';

/// Null where there is no service or it has not been reached.

@ProviderFor(desktopServiceRelease)
final desktopServiceReleaseProvider = DesktopServiceReleaseProvider._();

/// Null where there is no service or it has not been reached.

final class DesktopServiceReleaseProvider
    extends $FunctionalProvider<String?, String?, String?>
    with $Provider<String?> {
  /// Null where there is no service or it has not been reached.
  DesktopServiceReleaseProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'desktopServiceReleaseProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$desktopServiceReleaseHash();

  @$internal
  @override
  $ProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String? create(Ref ref) {
    return desktopServiceRelease(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$desktopServiceReleaseHash() =>
    r'a9ec835b08ced0b4a6a060becbffdb27430888df';
