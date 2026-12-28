// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'privacy_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(PrivacyController)
final privacyControllerProvider = PrivacyControllerProvider._();

final class PrivacyControllerProvider
    extends $NotifierProvider<PrivacyController, PrivacySettings> {
  PrivacyControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'privacyControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$privacyControllerHash();

  @$internal
  @override
  PrivacyController create() => PrivacyController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PrivacySettings value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PrivacySettings>(value),
    );
  }
}

String _$privacyControllerHash() => r'9988b6abb489cd7d11876d28ce72d37246066ac8';

abstract class _$PrivacyController extends $Notifier<PrivacySettings> {
  PrivacySettings build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PrivacySettings, PrivacySettings>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PrivacySettings, PrivacySettings>,
              PrivacySettings,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Per category, so a row watching one is not rebuilt by another.

@ProviderFor(privacyHides)
final privacyHidesProvider = PrivacyHidesFamily._();

/// Per category, so a row watching one is not rebuilt by another.

final class PrivacyHidesProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Per category, so a row watching one is not rebuilt by another.
  PrivacyHidesProvider._({
    required PrivacyHidesFamily super.from,
    required PrivacyCategory super.argument,
  }) : super(
         retry: null,
         name: r'privacyHidesProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$privacyHidesHash();

  @override
  String toString() {
    return r'privacyHidesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    final argument = this.argument as PrivacyCategory;
    return privacyHides(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PrivacyHidesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$privacyHidesHash() => r'55d5eca47f217feeebbc660ed5820d7e8d071192';

/// Per category, so a row watching one is not rebuilt by another.

final class PrivacyHidesFamily extends $Family
    with $FunctionalFamilyOverride<bool, PrivacyCategory> {
  PrivacyHidesFamily._()
    : super(
        retry: null,
        name: r'privacyHidesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// Per category, so a row watching one is not rebuilt by another.

  PrivacyHidesProvider call(PrivacyCategory category) =>
      PrivacyHidesProvider._(argument: category, from: this);

  @override
  String toString() => r'privacyHidesProvider';
}

/// Asked of the platform: Windows answers yes only with
/// `WDA_EXCLUDEFROMCAPTURE`, and the older value blacks the window out locally.

@ProviderFor(secureScreenSupported)
final secureScreenSupportedProvider = SecureScreenSupportedProvider._();

/// Asked of the platform: Windows answers yes only with
/// `WDA_EXCLUDEFROMCAPTURE`, and the older value blacks the window out locally.

final class SecureScreenSupportedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Asked of the platform: Windows answers yes only with
  /// `WDA_EXCLUDEFROMCAPTURE`, and the older value blacks the window out locally.
  SecureScreenSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'secureScreenSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$secureScreenSupportedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return secureScreenSupported(ref);
  }
}

String _$secureScreenSupportedHash() =>
    r'b87c107da19fecb247892a218f31bbe625d70f87';

/// Android alone: the desktop service has no shade to write into.

@ProviderFor(tunnelNotificationSupported)
final tunnelNotificationSupportedProvider =
    TunnelNotificationSupportedProvider._();

/// Android alone: the desktop service has no shade to write into.

final class TunnelNotificationSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Android alone: the desktop service has no shade to write into.
  TunnelNotificationSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelNotificationSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelNotificationSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return tunnelNotificationSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$tunnelNotificationSupportedHash() =>
    r'68dd3401cfd2a4172d69a8c15cb7c91d3f4c2ce1';

/// Hands the platform the choice for the tile and the widget, which outlive the
/// session. One call at a time, each with the choice as it stands by then.

@ProviderFor(ServerNameHiding)
final serverNameHidingProvider = ServerNameHidingProvider._();

/// Hands the platform the choice for the tile and the widget, which outlive the
/// session. One call at a time, each with the choice as it stands by then.
final class ServerNameHidingProvider
    extends $NotifierProvider<ServerNameHiding, void> {
  /// Hands the platform the choice for the tile and the widget, which outlive the
  /// session. One call at a time, each with the choice as it stands by then.
  ServerNameHidingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverNameHidingProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverNameHidingHash();

  @$internal
  @override
  ServerNameHiding create() => ServerNameHiding();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$serverNameHidingHash() => r'f559c971a799b7dd21843d586d29a210bbde15f3';

/// Hands the platform the choice for the tile and the widget, which outlive the
/// session. One call at a time, each with the choice as it stands by then.

abstract class _$ServerNameHiding extends $Notifier<void> {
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

/// Acted on by the service, so it travels with the config like the other
/// notification settings.

@ProviderFor(LockScreenNotificationController)
final lockScreenNotificationControllerProvider =
    LockScreenNotificationControllerProvider._();

/// Acted on by the service, so it travels with the config like the other
/// notification settings.
final class LockScreenNotificationControllerProvider
    extends $NotifierProvider<LockScreenNotificationController, bool> {
  /// Acted on by the service, so it travels with the config like the other
  /// notification settings.
  LockScreenNotificationControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'lockScreenNotificationControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$lockScreenNotificationControllerHash();

  @$internal
  @override
  LockScreenNotificationController create() =>
      LockScreenNotificationController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$lockScreenNotificationControllerHash() =>
    r'2c1776218287726e6e9ebdcdfe75ffac14a0c06b';

/// Acted on by the service, so it travels with the config like the other
/// notification settings.

abstract class _$LockScreenNotificationController extends $Notifier<bool> {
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

/// Not tied to the streamer mode, so switching that off to read something
/// does not open the shutter.

@ProviderFor(SecureScreenController)
final secureScreenControllerProvider = SecureScreenControllerProvider._();

/// Not tied to the streamer mode, so switching that off to read something
/// does not open the shutter.
final class SecureScreenControllerProvider
    extends $NotifierProvider<SecureScreenController, bool> {
  /// Not tied to the streamer mode, so switching that off to read something
  /// does not open the shutter.
  SecureScreenControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'secureScreenControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$secureScreenControllerHash();

  @$internal
  @override
  SecureScreenController create() => SecureScreenController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$secureScreenControllerHash() =>
    r'0423e82d55aeb9a516a72404924e3a1477dc6567';

/// Not tied to the streamer mode, so switching that off to read something
/// does not open the shutter.

abstract class _$SecureScreenController extends $Notifier<bool> {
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

/// Whether the window refused the last choice it was told, as opposed to what
/// was chosen.

@ProviderFor(SecureScreenRefused)
final secureScreenRefusedProvider = SecureScreenRefusedProvider._();

/// Whether the window refused the last choice it was told, as opposed to what
/// was chosen.
final class SecureScreenRefusedProvider
    extends $NotifierProvider<SecureScreenRefused, bool> {
  /// Whether the window refused the last choice it was told, as opposed to what
  /// was chosen.
  SecureScreenRefusedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'secureScreenRefusedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$secureScreenRefusedHash();

  @$internal
  @override
  SecureScreenRefused create() => SecureScreenRefused();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$secureScreenRefusedHash() =>
    r'69eeeafae4836a1810f94273edadf0b24b4d90a6';

/// Whether the window refused the last choice it was told, as opposed to what
/// was chosen.

abstract class _$SecureScreenRefused extends $Notifier<bool> {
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

/// Android alone: the providers to stand in for are its location providers.

@ProviderFor(locationOverrideSupported)
final locationOverrideSupportedProvider = LocationOverrideSupportedProvider._();

/// Android alone: the providers to stand in for are its location providers.

final class LocationOverrideSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Android alone: the providers to stand in for are its location providers.
  LocationOverrideSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'locationOverrideSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$locationOverrideSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return locationOverrideSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$locationOverrideSupportedHash() =>
    r'2652d1ee1e48003137a8234e381b97494cbd0ed6';

/// Acted on by the service, so it travels with the config.

@ProviderFor(LocationOverrideController)
final locationOverrideControllerProvider =
    LocationOverrideControllerProvider._();

/// Acted on by the service, so it travels with the config.
final class LocationOverrideControllerProvider
    extends $NotifierProvider<LocationOverrideController, bool> {
  /// Acted on by the service, so it travels with the config.
  LocationOverrideControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'locationOverrideControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$locationOverrideControllerHash();

  @$internal
  @override
  LocationOverrideController create() => LocationOverrideController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$locationOverrideControllerHash() =>
    r'867fe3368c50e07927428a45f49b62848db0a3a3';

/// Acted on by the service, so it travels with the config.

abstract class _$LocationOverrideController extends $Notifier<bool> {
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

/// Asked again on every resume: the choice is made in the developer settings,
/// which nothing here hears from.

@ProviderFor(mockLocationAllowed)
final mockLocationAllowedProvider = MockLocationAllowedProvider._();

/// Asked again on every resume: the choice is made in the developer settings,
/// which nothing here hears from.

final class MockLocationAllowedProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Asked again on every resume: the choice is made in the developer settings,
  /// which nothing here hears from.
  MockLocationAllowedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mockLocationAllowedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mockLocationAllowedHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return mockLocationAllowed(ref);
  }
}

String _$mockLocationAllowedHash() =>
    r'a06f3fde33b9d4325304b71adb615668fea58039';

/// What the switch would do with the server in use. A pending answer counts as yes.

@ProviderFor(locationOverrideStatus)
final locationOverrideStatusProvider = LocationOverrideStatusProvider._();

/// What the switch would do with the server in use. A pending answer counts as yes.

final class LocationOverrideStatusProvider
    extends
        $FunctionalProvider<
          LocationOverrideStatus,
          LocationOverrideStatus,
          LocationOverrideStatus
        >
    with $Provider<LocationOverrideStatus> {
  /// What the switch would do with the server in use. A pending answer counts as yes.
  LocationOverrideStatusProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'locationOverrideStatusProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$locationOverrideStatusHash();

  @$internal
  @override
  $ProviderElement<LocationOverrideStatus> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  LocationOverrideStatus create(Ref ref) {
    return locationOverrideStatus(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LocationOverrideStatus value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LocationOverrideStatus>(value),
    );
  }
}

String _$locationOverrideStatusHash() =>
    r'2a78478a87458cbbd3349c75fb86982f485ef605';
