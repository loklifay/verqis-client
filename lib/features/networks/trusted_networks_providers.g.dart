// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'trusted_networks_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(trustedNetworksSupported)
final trustedNetworksSupportedProvider = TrustedNetworksSupportedProvider._();

final class TrustedNetworksSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  TrustedNetworksSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'trustedNetworksSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$trustedNetworksSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return trustedNetworksSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$trustedNetworksSupportedHash() =>
    r'c2401983884f04865769e3c095d1a2ee93731649';

/// True where the side acting on the rules outlives the application (the
/// desktop service). On Android [AutoConnect] carries half of the decision.

@ProviderFor(networkRulesInService)
final networkRulesInServiceProvider = NetworkRulesInServiceProvider._();

/// True where the side acting on the rules outlives the application (the
/// desktop service). On Android [AutoConnect] carries half of the decision.

final class NetworkRulesInServiceProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// True where the side acting on the rules outlives the application (the
  /// desktop service). On Android [AutoConnect] carries half of the decision.
  NetworkRulesInServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkRulesInServiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkRulesInServiceHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return networkRulesInService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$networkRulesInServiceHash() =>
    r'4e99dff5615b45b3eae40452fbaa53fc85b6e472';

/// The document both controllers below show a part of. Whoever writes it past
/// them invalidates this one.

@ProviderFor(NetworkRulesController)
final networkRulesControllerProvider = NetworkRulesControllerProvider._();

/// The document both controllers below show a part of. Whoever writes it past
/// them invalidates this one.
final class NetworkRulesControllerProvider
    extends $AsyncNotifierProvider<NetworkRulesController, NetworkRules> {
  /// The document both controllers below show a part of. Whoever writes it past
  /// them invalidates this one.
  NetworkRulesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkRulesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkRulesControllerHash();

  @$internal
  @override
  NetworkRulesController create() => NetworkRulesController();
}

String _$networkRulesControllerHash() =>
    r'a2a3ce9842babe6640ea4cf63e7d2293786799a7';

/// The document both controllers below show a part of. Whoever writes it past
/// them invalidates this one.

abstract class _$NetworkRulesController extends $AsyncNotifier<NetworkRules> {
  FutureOr<NetworkRules> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<NetworkRules>, NetworkRules>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<NetworkRules>, NetworkRules>,
              AsyncValue<NetworkRules>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Membership is the mark: a network in the list is trusted.

@ProviderFor(TrustedNetworksController)
final trustedNetworksControllerProvider = TrustedNetworksControllerProvider._();

/// Membership is the mark: a network in the list is trusted.
final class TrustedNetworksControllerProvider
    extends
        $AsyncNotifierProvider<
          TrustedNetworksController,
          List<TrustedNetwork>
        > {
  /// Membership is the mark: a network in the list is trusted.
  TrustedNetworksControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'trustedNetworksControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$trustedNetworksControllerHash();

  @$internal
  @override
  TrustedNetworksController create() => TrustedNetworksController();
}

String _$trustedNetworksControllerHash() =>
    r'8009f14ee97e10eb538e0736559f77865044bebc';

/// Membership is the mark: a network in the list is trusted.

abstract class _$TrustedNetworksController
    extends $AsyncNotifier<List<TrustedNetwork>> {
  FutureOr<List<TrustedNetwork>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<AsyncValue<List<TrustedNetwork>>, List<TrustedNetwork>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<List<TrustedNetwork>>,
                List<TrustedNetwork>
              >,
              AsyncValue<List<TrustedNetwork>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The server chosen for a kind of network or for one network. The rest go to
/// the active server.

@ProviderFor(NetworkServersController)
final networkServersControllerProvider = NetworkServersControllerProvider._();

/// The server chosen for a kind of network or for one network. The rest go to
/// the active server.
final class NetworkServersControllerProvider
    extends
        $AsyncNotifierProvider<
          NetworkServersController,
          List<NetworkServerRule>
        > {
  /// The server chosen for a kind of network or for one network. The rest go to
  /// the active server.
  NetworkServersControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkServersControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkServersControllerHash();

  @$internal
  @override
  NetworkServersController create() => NetworkServersController();
}

String _$networkServersControllerHash() =>
    r'777c2dd2783879809be221e342e59f27e280f638';

/// The server chosen for a kind of network or for one network. The rest go to
/// the active server.

abstract class _$NetworkServersController
    extends $AsyncNotifier<List<NetworkServerRule>> {
  FutureOr<List<NetworkServerRule>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<List<NetworkServerRule>>,
              List<NetworkServerRule>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<List<NetworkServerRule>>,
                List<NetworkServerRule>
              >,
              AsyncValue<List<NetworkServerRule>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Its own leaf, so a screen watching it does not rebuild on every counter.

@ProviderFor(ServiceNetworkController)
final serviceNetworkControllerProvider = ServiceNetworkControllerProvider._();

/// Its own leaf, so a screen watching it does not rebuild on every counter.
final class ServiceNetworkControllerProvider
    extends $NotifierProvider<ServiceNetworkController, ObservedNetwork?> {
  /// Its own leaf, so a screen watching it does not rebuild on every counter.
  ServiceNetworkControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceNetworkControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceNetworkControllerHash();

  @$internal
  @override
  ServiceNetworkController create() => ServiceNetworkController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ObservedNetwork? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ObservedNetwork?>(value),
    );
  }
}

String _$serviceNetworkControllerHash() =>
    r'929c09b2172ca42fb992ede4614fe9d4cdb84600';

/// Its own leaf, so a screen watching it does not rebuild on every counter.

abstract class _$ServiceNetworkController extends $Notifier<ObservedNetwork?> {
  ObservedNetwork? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ObservedNetwork?, ObservedNetwork?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ObservedNetwork?, ObservedNetwork?>,
              ObservedNetwork?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// On the desktop taken from the service status, since asking again here could
/// name a network the service made no decision about. Kept alive: the server
/// measurement reads it from an app-long provider, every reader invalidates it first.

@ProviderFor(currentNetwork)
final currentNetworkProvider = CurrentNetworkProvider._();

/// On the desktop taken from the service status, since asking again here could
/// name a network the service made no decision about. Kept alive: the server
/// measurement reads it from an app-long provider, every reader invalidates it first.

final class CurrentNetworkProvider
    extends
        $FunctionalProvider<
          AsyncValue<ObservedNetwork?>,
          ObservedNetwork?,
          FutureOr<ObservedNetwork?>
        >
    with $FutureModifier<ObservedNetwork?>, $FutureProvider<ObservedNetwork?> {
  /// On the desktop taken from the service status, since asking again here could
  /// name a network the service made no decision about. Kept alive: the server
  /// measurement reads it from an app-long provider, every reader invalidates it first.
  CurrentNetworkProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'currentNetworkProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$currentNetworkHash();

  @$internal
  @override
  $FutureProviderElement<ObservedNetwork?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ObservedNetwork?> create(Ref ref) {
    return currentNetwork(ref);
  }
}

String _$currentNetworkHash() => r'16ae4b5089da5728300557bd90005cd604696b9a';

/// Always true on the desktop, where the service reads the SSID. Elsewhere
/// re-asked on resume, since the permission can be given in system settings.

@ProviderFor(networkNamesGranted)
final networkNamesGrantedProvider = NetworkNamesGrantedProvider._();

/// Always true on the desktop, where the service reads the SSID. Elsewhere
/// re-asked on resume, since the permission can be given in system settings.

final class NetworkNamesGrantedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Always true on the desktop, where the service reads the SSID. Elsewhere
  /// re-asked on resume, since the permission can be given in system settings.
  NetworkNamesGrantedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkNamesGrantedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkNamesGrantedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return networkNamesGranted(ref);
  }
}

String _$networkNamesGrantedHash() =>
    r'2c02aacd196c64ee56bd1bb7e647260eb0f6610a';

/// Whether a name can be obtained here at all. True on the desktop, where the
/// service reads it regardless. False from Android 13, where no permission this
/// build asks for yields one.

@ProviderFor(networkNamesSupported)
final networkNamesSupportedProvider = NetworkNamesSupportedProvider._();

/// Whether a name can be obtained here at all. True on the desktop, where the
/// service reads it regardless. False from Android 13, where no permission this
/// build asks for yields one.

final class NetworkNamesSupportedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Whether a name can be obtained here at all. True on the desktop, where the
  /// service reads it regardless. False from Android 13, where no permission this
  /// build asks for yields one.
  NetworkNamesSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkNamesSupportedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkNamesSupportedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return networkNamesSupported(ref);
  }
}

String _$networkNamesSupportedHash() =>
    r'0247a81e6064b3731626a99417b7f8d0ed098487';
