// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'service_mark_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The last answers of the services by server id, kept on this device.

@ProviderFor(ServiceMarks)
final serviceMarksProvider = ServiceMarksProvider._();

/// The last answers of the services by server id, kept on this device.
final class ServiceMarksProvider
    extends $NotifierProvider<ServiceMarks, Map<String, ServiceMark>> {
  /// The last answers of the services by server id, kept on this device.
  ServiceMarksProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceMarksProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceMarksHash();

  @$internal
  @override
  ServiceMarks create() => ServiceMarks();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, ServiceMark> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, ServiceMark>>(value),
    );
  }
}

String _$serviceMarksHash() => r'925086e7843aa722c4863a69dca31a269f1f00e4';

/// The last answers of the services by server id, kept on this device.

abstract class _$ServiceMarks extends $Notifier<Map<String, ServiceMark>> {
  Map<String, ServiceMark> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<Map<String, ServiceMark>, Map<String, ServiceMark>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, ServiceMark>, Map<String, ServiceMark>>,
              Map<String, ServiceMark>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(serviceAsker)
final serviceAskerProvider = ServiceAskerProvider._();

final class ServiceAskerProvider
    extends $FunctionalProvider<ServiceAsker, ServiceAsker, ServiceAsker>
    with $Provider<ServiceAsker> {
  ServiceAskerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceAskerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceAskerHash();

  @$internal
  @override
  $ProviderElement<ServiceAsker> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ServiceAsker create(Ref ref) {
    return serviceAsker(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServiceAsker value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServiceAsker>(value),
    );
  }
}

String _$serviceAskerHash() => r'428bf77a27f0b3e3f396497a7ea2831e282b3892';

/// Asks the services through the live tunnel, only when pressed. The answers
/// go to [ServiceMarks], under the server the session is on.

@ProviderFor(TunnelServiceCheckController)
final tunnelServiceCheckControllerProvider =
    TunnelServiceCheckControllerProvider._();

/// Asks the services through the live tunnel, only when pressed. The answers
/// go to [ServiceMarks], under the server the session is on.
final class TunnelServiceCheckControllerProvider
    extends
        $NotifierProvider<TunnelServiceCheckController, TunnelServiceCheck> {
  /// Asks the services through the live tunnel, only when pressed. The answers
  /// go to [ServiceMarks], under the server the session is on.
  TunnelServiceCheckControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelServiceCheckControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelServiceCheckControllerHash();

  @$internal
  @override
  TunnelServiceCheckController create() => TunnelServiceCheckController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TunnelServiceCheck value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TunnelServiceCheck>(value),
    );
  }
}

String _$tunnelServiceCheckControllerHash() =>
    r'64e32b77b1b5c1b21eff49a75aa431586bdaebcd';

/// Asks the services through the live tunnel, only when pressed. The answers
/// go to [ServiceMarks], under the server the session is on.

abstract class _$TunnelServiceCheckController
    extends $Notifier<TunnelServiceCheck> {
  TunnelServiceCheck build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TunnelServiceCheck, TunnelServiceCheck>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TunnelServiceCheck, TunnelServiceCheck>,
              TunnelServiceCheck,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
