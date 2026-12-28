// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'proxy_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Windows through the service, Android in a foreground service of its own.

@ProviderFor(proxyModeSupported)
final proxyModeSupportedProvider = ProxyModeSupportedProvider._();

/// Windows through the service, Android in a foreground service of its own.

final class ProxyModeSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Windows through the service, Android in a foreground service of its own.
  ProxyModeSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'proxyModeSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$proxyModeSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return proxyModeSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$proxyModeSupportedHash() =>
    r'75c85c018f0419269bf0c02fbfb353c98dd9e18d';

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

String _$portProbeHash() => r'8fdeef1c50b97454a3ac72c05013ace6aa10a5c5';

@ProviderFor(portPicker)
final portPickerProvider = PortPickerProvider._();

final class PortPickerProvider
    extends $FunctionalProvider<PortPicker, PortPicker, PortPicker>
    with $Provider<PortPicker> {
  PortPickerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'portPickerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$portPickerHash();

  @$internal
  @override
  $ProviderElement<PortPicker> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PortPicker create(Ref ref) {
    return portPicker(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PortPicker value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PortPicker>(value),
    );
  }
}

String _$portPickerHash() => r'c40db31e24026141558325ccf48b0eaadfb2d268';

/// Asked when a refusal is shown, so the name is today's and not the one the
/// refusal saw.

@ProviderFor(portHolder)
final portHolderProvider = PortHolderFamily._();

/// Asked when a refusal is shown, so the name is today's and not the one the
/// refusal saw.

final class PortHolderProvider
    extends
        $FunctionalProvider<
          AsyncValue<PortHolder?>,
          PortHolder?,
          FutureOr<PortHolder?>
        >
    with $FutureModifier<PortHolder?>, $FutureProvider<PortHolder?> {
  /// Asked when a refusal is shown, so the name is today's and not the one the
  /// refusal saw.
  PortHolderProvider._({
    required PortHolderFamily super.from,
    required int super.argument,
  }) : super(
         retry: null,
         name: r'portHolderProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$portHolderHash();

  @override
  String toString() {
    return r'portHolderProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<PortHolder?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<PortHolder?> create(Ref ref) {
    final argument = this.argument as int;
    return portHolder(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is PortHolderProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$portHolderHash() => r'7bcdf94e4cd06309cea1ba69baf717d16e6d10a5';

/// Asked when a refusal is shown, so the name is today's and not the one the
/// refusal saw.

final class PortHolderFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<PortHolder?>, int> {
  PortHolderFamily._()
    : super(
        retry: null,
        name: r'portHolderProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Asked when a refusal is shown, so the name is today's and not the one the
  /// refusal saw.

  PortHolderProvider call(int port) =>
      PortHolderProvider._(argument: port, from: this);

  @override
  String toString() => r'portHolderProvider';
}

@ProviderFor(ProxyProfileController)
final proxyProfileControllerProvider = ProxyProfileControllerProvider._();

final class ProxyProfileControllerProvider
    extends $AsyncNotifierProvider<ProxyProfileController, ProxyProfile> {
  ProxyProfileControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'proxyProfileControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$proxyProfileControllerHash();

  @$internal
  @override
  ProxyProfileController create() => ProxyProfileController();
}

String _$proxyProfileControllerHash() =>
    r'48db5f3fc6d9ea487a0e0e013292436a70049005';

abstract class _$ProxyProfileController extends $AsyncNotifier<ProxyProfile> {
  FutureOr<ProxyProfile> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<ProxyProfile>, ProxyProfile>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<ProxyProfile>, ProxyProfile>,
              AsyncValue<ProxyProfile>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The invitations to the shared port in force, null where it takes none. The
/// platform tells of an end with its next status, so the clock is read here.

@ProviderFor(ProxyGuests)
final proxyGuestsProvider = ProxyGuestsProvider._();

/// The invitations to the shared port in force, null where it takes none. The
/// platform tells of an end with its next status, so the clock is read here.
final class ProxyGuestsProvider
    extends $NotifierProvider<ProxyGuests, List<ProxyGuest>?> {
  /// The invitations to the shared port in force, null where it takes none. The
  /// platform tells of an end with its next status, so the clock is read here.
  ProxyGuestsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'proxyGuestsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$proxyGuestsHash();

  @$internal
  @override
  ProxyGuests create() => ProxyGuests();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<ProxyGuest>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<ProxyGuest>?>(value),
    );
  }
}

String _$proxyGuestsHash() => r'5f1f0a99fda0021c51e8fc9320c0471600247834';

/// The invitations to the shared port in force, null where it takes none. The
/// platform tells of an end with its next status, so the clock is read here.

abstract class _$ProxyGuests extends $Notifier<List<ProxyGuest>?> {
  List<ProxyGuest>? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<ProxyGuest>?, List<ProxyGuest>?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<ProxyGuest>?, List<ProxyGuest>?>,
              List<ProxyGuest>?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Where a shared port would be heard before a session raises it, by the
/// rule a sharing session names its own. Asked again as the network moves.

@ProviderFor(plannedShareNetworks)
final plannedShareNetworksProvider = PlannedShareNetworksProvider._();

/// Where a shared port would be heard before a session raises it, by the
/// rule a sharing session names its own. Asked again as the network moves.

final class PlannedShareNetworksProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ProxyAddress>>,
          List<ProxyAddress>,
          FutureOr<List<ProxyAddress>>
        >
    with
        $FutureModifier<List<ProxyAddress>>,
        $FutureProvider<List<ProxyAddress>> {
  /// Where a shared port would be heard before a session raises it, by the
  /// rule a sharing session names its own. Asked again as the network moves.
  PlannedShareNetworksProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'plannedShareNetworksProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$plannedShareNetworksHash();

  @$internal
  @override
  $FutureProviderElement<List<ProxyAddress>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<ProxyAddress>> create(Ref ref) {
    return plannedShareNetworks(ref);
  }
}

String _$plannedShareNetworksHash() =>
    r'b4e8d519bfb5b13ed285f64b0534236cfcfae96e';

/// [ProxyProfile.disabled] wherever no port can be raised.

@ProviderFor(activeProxyProfile)
final activeProxyProfileProvider = ActiveProxyProfileProvider._();

/// [ProxyProfile.disabled] wherever no port can be raised.

final class ActiveProxyProfileProvider
    extends $FunctionalProvider<ProxyProfile, ProxyProfile, ProxyProfile>
    with $Provider<ProxyProfile> {
  /// [ProxyProfile.disabled] wherever no port can be raised.
  ActiveProxyProfileProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeProxyProfileProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeProxyProfileHash();

  @$internal
  @override
  $ProviderElement<ProxyProfile> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ProxyProfile create(Ref ref) {
    return activeProxyProfile(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProxyProfile value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProxyProfile>(value),
    );
  }
}

String _$activeProxyProfileHash() =>
    r'6adbdacbeb73982152327712b72e565ab8342b34';
