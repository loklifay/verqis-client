// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'protection_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// False on Linux, which has no one way to ask, and on a device without a
/// screen lock.

@ProviderFor(userCheckSupported)
final userCheckSupportedProvider = UserCheckSupportedProvider._();

/// False on Linux, which has no one way to ask, and on a device without a
/// screen lock.

final class UserCheckSupportedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// False on Linux, which has no one way to ask, and on a device without a
  /// screen lock.
  UserCheckSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'userCheckSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$userCheckSupportedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return userCheckSupported(ref);
  }
}

String _$userCheckSupportedHash() =>
    r'3589fbb3c539768c37a386d9e7e62293562293b2';

/// Whether the person at the device was recognised lately.

@ProviderFor(UserCheckController)
final userCheckControllerProvider = UserCheckControllerProvider._();

/// Whether the person at the device was recognised lately.
final class UserCheckControllerProvider
    extends $NotifierProvider<UserCheckController, DateTime?> {
  /// Whether the person at the device was recognised lately.
  UserCheckControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'userCheckControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$userCheckControllerHash();

  @$internal
  @override
  UserCheckController create() => UserCheckController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime?>(value),
    );
  }
}

String _$userCheckControllerHash() =>
    r'd3cd6ff61c68fdfbbda8545da80265234ffa6730';

/// Whether the person at the device was recognised lately.

abstract class _$UserCheckController extends $Notifier<DateTime?> {
  DateTime? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DateTime?, DateTime?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DateTime?, DateTime?>,
              DateTime?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(ProtectionController)
final protectionControllerProvider = ProtectionControllerProvider._();

final class ProtectionControllerProvider
    extends $NotifierProvider<ProtectionController, Protection> {
  ProtectionControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'protectionControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$protectionControllerHash();

  @$internal
  @override
  ProtectionController create() => ProtectionController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Protection value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Protection>(value),
    );
  }
}

String _$protectionControllerHash() =>
    r'402fdcba463208586ad0df54bf66cba19bf63f72';

abstract class _$ProtectionController extends $Notifier<Protection> {
  Protection build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Protection, Protection>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Protection, Protection>,
              Protection,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
