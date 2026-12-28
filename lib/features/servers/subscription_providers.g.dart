// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'subscription_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// A seam, so tests need no network. The application names itself unless the
/// subscription names another agent: a panel picks the format of its answer
/// by the agent.

@ProviderFor(subscriptionFetch)
final subscriptionFetchProvider = SubscriptionFetchProvider._();

/// A seam, so tests need no network. The application names itself unless the
/// subscription names another agent: a panel picks the format of its answer
/// by the agent.

final class SubscriptionFetchProvider
    extends
        $FunctionalProvider<
          SubscriptionFetch,
          SubscriptionFetch,
          SubscriptionFetch
        >
    with $Provider<SubscriptionFetch> {
  /// A seam, so tests need no network. The application names itself unless the
  /// subscription names another agent: a panel picks the format of its answer
  /// by the agent.
  SubscriptionFetchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'subscriptionFetchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$subscriptionFetchHash();

  @$internal
  @override
  $ProviderElement<SubscriptionFetch> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  SubscriptionFetch create(Ref ref) {
    return subscriptionFetch(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SubscriptionFetch value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SubscriptionFetch>(value),
    );
  }
}

String _$subscriptionFetchHash() => r'e03abc40b0ce2e1c4db59d2e32a73981a855d802';

/// Read only for a subscription allowed to send it.

@ProviderFor(deviceIdentity)
final deviceIdentityProvider = DeviceIdentityProvider._();

/// Read only for a subscription allowed to send it.

final class DeviceIdentityProvider
    extends
        $FunctionalProvider<
          AsyncValue<Result<DeviceIdentity>>,
          Result<DeviceIdentity>,
          FutureOr<Result<DeviceIdentity>>
        >
    with
        $FutureModifier<Result<DeviceIdentity>>,
        $FutureProvider<Result<DeviceIdentity>> {
  /// Read only for a subscription allowed to send it.
  DeviceIdentityProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'deviceIdentityProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$deviceIdentityHash();

  @$internal
  @override
  $FutureProviderElement<Result<DeviceIdentity>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Result<DeviceIdentity>> create(Ref ref) {
    return deviceIdentity(ref);
  }
}

String _$deviceIdentityHash() => r'54f8c99b74abe49957fc130889a279716319e340';

/// The ids of the subscriptions being fetched right now.

@ProviderFor(SubscriptionsController)
final subscriptionsControllerProvider = SubscriptionsControllerProvider._();

/// The ids of the subscriptions being fetched right now.
final class SubscriptionsControllerProvider
    extends $NotifierProvider<SubscriptionsController, Set<String>> {
  /// The ids of the subscriptions being fetched right now.
  SubscriptionsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'subscriptionsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$subscriptionsControllerHash();

  @$internal
  @override
  SubscriptionsController create() => SubscriptionsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$subscriptionsControllerHash() =>
    r'1978c5ab3b21919619dc4b29d270a639137e3972';

/// The ids of the subscriptions being fetched right now.

abstract class _$SubscriptionsController extends $Notifier<Set<String>> {
  Set<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<String>, Set<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<String>, Set<String>>,
              Set<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Null where nothing ticks, so a widget test holds no timer.

@ProviderFor(subscriptionTick)
final subscriptionTickProvider = SubscriptionTickProvider._();

/// Null where nothing ticks, so a widget test holds no timer.

final class SubscriptionTickProvider
    extends $FunctionalProvider<Duration?, Duration?, Duration?>
    with $Provider<Duration?> {
  /// Null where nothing ticks, so a widget test holds no timer.
  SubscriptionTickProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'subscriptionTickProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$subscriptionTickHash();

  @$internal
  @override
  $ProviderElement<Duration?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration? create(Ref ref) {
    return subscriptionTick(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration?>(value),
    );
  }
}

String _$subscriptionTickHash() => r'2c2ebc80174dba7410d4a7dfe044fe054e393a85';

/// Checks the intervals on a tick and retries a failed subscription once a
/// tunnel comes up, Premium groups as well. Runs only while the application runs.

@ProviderFor(SubscriptionUpkeep)
final subscriptionUpkeepProvider = SubscriptionUpkeepProvider._();

/// Checks the intervals on a tick and retries a failed subscription once a
/// tunnel comes up, Premium groups as well. Runs only while the application runs.
final class SubscriptionUpkeepProvider
    extends $NotifierProvider<SubscriptionUpkeep, void> {
  /// Checks the intervals on a tick and retries a failed subscription once a
  /// tunnel comes up, Premium groups as well. Runs only while the application runs.
  SubscriptionUpkeepProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'subscriptionUpkeepProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$subscriptionUpkeepHash();

  @$internal
  @override
  SubscriptionUpkeep create() => SubscriptionUpkeep();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$subscriptionUpkeepHash() =>
    r'87cecc6bc4ae0e7dbb9ec1b48493a2c290f04c64';

/// Checks the intervals on a tick and retries a failed subscription once a
/// tunnel comes up, Premium groups as well. Runs only while the application runs.

abstract class _$SubscriptionUpkeep extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
