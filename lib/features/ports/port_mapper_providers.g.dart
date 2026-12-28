// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'port_mapper_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(portMapperReach)
final portMapperReachProvider = PortMapperReachProvider._();

final class PortMapperReachProvider
    extends
        $FunctionalProvider<
          PortMapperReach?,
          PortMapperReach?,
          PortMapperReach?
        >
    with $Provider<PortMapperReach?> {
  PortMapperReachProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'portMapperReachProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$portMapperReachHash();

  @$internal
  @override
  $ProviderElement<PortMapperReach?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PortMapperReach? create(Ref ref) {
    return portMapperReach(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PortMapperReach? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PortMapperReach?>(value),
    );
  }
}

String _$portMapperReachHash() => r'e304a028d95dc6d40c3fbdf3de150bea6e506e43';

@ProviderFor(portMapperTarget)
final portMapperTargetProvider = PortMapperTargetProvider._();

final class PortMapperTargetProvider
    extends $FunctionalProvider<SessionTarget?, SessionTarget?, SessionTarget?>
    with $Provider<SessionTarget?> {
  PortMapperTargetProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'portMapperTargetProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$portMapperTargetHash();

  @$internal
  @override
  $ProviderElement<SessionTarget?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SessionTarget? create(Ref ref) {
    return portMapperTarget(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SessionTarget? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SessionTarget?>(value),
    );
  }
}

String _$portMapperTargetHash() => r'058a89c570dae2bc694bf5396536fa9d63b5f44c';

@ProviderFor(sessionPortMapper)
final sessionPortMapperProvider = SessionPortMapperProvider._();

final class SessionPortMapperProvider
    extends
        $FunctionalProvider<
          AsyncValue<PortMapper?>,
          PortMapper?,
          FutureOr<PortMapper?>
        >
    with $FutureModifier<PortMapper?>, $FutureProvider<PortMapper?> {
  SessionPortMapperProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionPortMapperProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionPortMapperHash();

  @$internal
  @override
  $FutureProviderElement<PortMapper?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<PortMapper?> create(Ref ref) {
    return sessionPortMapper(ref);
  }
}

String _$sessionPortMapperHash() => r'59d676627572e7a312c4c74275823eb37a3d53f0';

/// Null where the session's server runs no mapper or says nothing. Kept
/// alive: the settings list asks it whether to offer the screen.

@ProviderFor(PortMapperStatusController)
final portMapperStatusControllerProvider =
    PortMapperStatusControllerProvider._();

/// Null where the session's server runs no mapper or says nothing. Kept
/// alive: the settings list asks it whether to offer the screen.
final class PortMapperStatusControllerProvider
    extends
        $AsyncNotifierProvider<PortMapperStatusController, PortMapperStatus?> {
  /// Null where the session's server runs no mapper or says nothing. Kept
  /// alive: the settings list asks it whether to offer the screen.
  PortMapperStatusControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'portMapperStatusControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$portMapperStatusControllerHash();

  @$internal
  @override
  PortMapperStatusController create() => PortMapperStatusController();
}

String _$portMapperStatusControllerHash() =>
    r'28dc115a0c226eed1890d2fb5effbeac858b5ee4';

/// Null where the session's server runs no mapper or says nothing. Kept
/// alive: the settings list asks it whether to offer the screen.

abstract class _$PortMapperStatusController
    extends $AsyncNotifier<PortMapperStatus?> {
  FutureOr<PortMapperStatus?> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<PortMapperStatus?>, PortMapperStatus?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<PortMapperStatus?>, PortMapperStatus?>,
              AsyncValue<PortMapperStatus?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(SessionPortEnabled)
final sessionPortEnabledProvider = SessionPortEnabledProvider._();

final class SessionPortEnabledProvider
    extends $NotifierProvider<SessionPortEnabled, bool> {
  SessionPortEnabledProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionPortEnabledProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionPortEnabledHash();

  @$internal
  @override
  SessionPortEnabled create() => SessionPortEnabled();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sessionPortEnabledHash() =>
    r'3bcd75931444bd86f010229ef94a6162908ef997';

abstract class _$SessionPortEnabled extends $Notifier<bool> {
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

/// The number the session last held, by server id.

@ProviderFor(SessionPortNumbers)
final sessionPortNumbersProvider = SessionPortNumbersProvider._();

/// The number the session last held, by server id.
final class SessionPortNumbersProvider
    extends $NotifierProvider<SessionPortNumbers, Map<String, int>> {
  /// The number the session last held, by server id.
  SessionPortNumbersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionPortNumbersProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionPortNumbersHash();

  @$internal
  @override
  SessionPortNumbers create() => SessionPortNumbers();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, int> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, int>>(value),
    );
  }
}

String _$sessionPortNumbersHash() =>
    r'3ee5b3aedf4ea025d23b9841d35d4523687b45f8';

/// The number the session last held, by server id.

abstract class _$SessionPortNumbers extends $Notifier<Map<String, int>> {
  Map<String, int> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Map<String, int>, Map<String, int>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, int>, Map<String, int>>,
              Map<String, int>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Like Proton's: while on, the session holds one port of the pool for both
/// transports and renews it. The same number is asked for again on the same
/// server, so a program configured with it keeps working.

@ProviderFor(SessionPort)
final sessionPortProvider = SessionPortProvider._();

/// Like Proton's: while on, the session holds one port of the pool for both
/// transports and renews it. The same number is asked for again on the same
/// server, so a program configured with it keeps working.
final class SessionPortProvider
    extends $NotifierProvider<SessionPort, PortLease?> {
  /// Like Proton's: while on, the session holds one port of the pool for both
  /// transports and renews it. The same number is asked for again on the same
  /// server, so a program configured with it keeps working.
  SessionPortProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionPortProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionPortHash();

  @$internal
  @override
  SessionPort create() => SessionPort();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PortLease? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PortLease?>(value),
    );
  }
}

String _$sessionPortHash() => r'c8986b109c77a9b22c14b76df99913420e0063a0';

/// Like Proton's: while on, the session holds one port of the pool for both
/// transports and renews it. The same number is asked for again on the same
/// server, so a program configured with it keeps working.

abstract class _$SessionPort extends $Notifier<PortLease?> {
  PortLease? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PortLease?, PortLease?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PortLease?, PortLease?>,
              PortLease?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
