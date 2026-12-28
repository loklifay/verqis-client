// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'traffic_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// True where the app can own the routing table and the firewall.

@ProviderFor(onDesktopHost)
final onDesktopHostProvider = OnDesktopHostProvider._();

/// True where the app can own the routing table and the firewall.

final class OnDesktopHostProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// True where the app can own the routing table and the firewall.
  OnDesktopHostProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'onDesktopHostProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$onDesktopHostHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return onDesktopHost(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$onDesktopHostHash() => r'a9501514103f5b4e0826048b4854fbe131fd5fbe';

@ProviderFor(waitForNetworkSupported)
final waitForNetworkSupportedProvider = WaitForNetworkSupportedProvider._();

final class WaitForNetworkSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  WaitForNetworkSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'waitForNetworkSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$waitForNetworkSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return waitForNetworkSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$waitForNetworkSupportedHash() =>
    r'f40c7487c751cf0c47e63d55aa991a12c6b66546';

/// Android alone: on the desktop the engine's socket is created by
/// `amneziawg-windows`, and reaching it would mean forking that file.

@ProviderFor(dualPathSupported)
final dualPathSupportedProvider = DualPathSupportedProvider._();

/// Android alone: on the desktop the engine's socket is created by
/// `amneziawg-windows`, and reaching it would mean forking that file.

final class DualPathSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Android alone: on the desktop the engine's socket is created by
  /// `amneziawg-windows`, and reaching it would mean forking that file.
  DualPathSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dualPathSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dualPathSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return dualPathSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$dualPathSupportedHash() => r'10a0c9d6e1eb0ffdb151573e5c51420234a03057';

/// The desktop service turns DNS answers into routes. Android classifies flows.

@ProviderFor(nameRouting)
final nameRoutingProvider = NameRoutingProvider._();

/// The desktop service turns DNS answers into routes. Android classifies flows.

final class NameRoutingProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// The desktop service turns DNS answers into routes. Android classifies flows.
  NameRoutingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'nameRoutingProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nameRoutingHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return nameRouting(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$nameRoutingHash() => r'0ccbe3a47d8a19731bec4b1472e95b65d196790b';

/// Replaced in tests, which must not wait for a network.

@ProviderFor(ruleSourceFetch)
final ruleSourceFetchProvider = RuleSourceFetchProvider._();

/// Replaced in tests, which must not wait for a network.

final class RuleSourceFetchProvider
    extends
        $FunctionalProvider<RuleSourceFetch, RuleSourceFetch, RuleSourceFetch>
    with $Provider<RuleSourceFetch> {
  /// Replaced in tests, which must not wait for a network.
  RuleSourceFetchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleSourceFetchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleSourceFetchHash();

  @$internal
  @override
  $ProviderElement<RuleSourceFetch> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  RuleSourceFetch create(Ref ref) {
    return ruleSourceFetch(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RuleSourceFetch value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RuleSourceFetch>(value),
    );
  }
}

String _$ruleSourceFetchHash() => r'd20fa14962117623697cc9363b87166d56ffc33a';

/// Its own provider, so a test about lists need not build the tunnel stack.

@ProviderFor(tunnelIsUp)
final tunnelIsUpProvider = TunnelIsUpProvider._();

/// Its own provider, so a test about lists need not build the tunnel stack.

final class TunnelIsUpProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Its own provider, so a test about lists need not build the tunnel stack.
  TunnelIsUpProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelIsUpProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelIsUpHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return tunnelIsUp(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$tunnelIsUpHash() => r'7d3d1d31f6eea41ab95b15cbe0638ab4e08bba8f';

/// The pauses of blocked apps not over yet, read again when the soonest ends.

@ProviderFor(blockedAppPausesNow)
final blockedAppPausesNowProvider = BlockedAppPausesNowProvider._();

/// The pauses of blocked apps not over yet, read again when the soonest ends.

final class BlockedAppPausesNowProvider
    extends
        $FunctionalProvider<
          Map<String, DateTime>,
          Map<String, DateTime>,
          Map<String, DateTime>
        >
    with $Provider<Map<String, DateTime>> {
  /// The pauses of blocked apps not over yet, read again when the soonest ends.
  BlockedAppPausesNowProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'blockedAppPausesNowProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$blockedAppPausesNowHash();

  @$internal
  @override
  $ProviderElement<Map<String, DateTime>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Map<String, DateTime> create(Ref ref) {
    return blockedAppPausesNow(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, DateTime> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, DateTime>>(value),
    );
  }
}

String _$blockedAppPausesNowHash() =>
    r'554ff40a4581bb945cf4aaac2c0dc8fade09f096';

@ProviderFor(TrafficPolicyController)
final trafficPolicyControllerProvider = TrafficPolicyControllerProvider._();

final class TrafficPolicyControllerProvider
    extends $AsyncNotifierProvider<TrafficPolicyController, TrafficPolicy> {
  TrafficPolicyControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'trafficPolicyControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$trafficPolicyControllerHash();

  @$internal
  @override
  TrafficPolicyController create() => TrafficPolicyController();
}

String _$trafficPolicyControllerHash() =>
    r'2bb934739378bec8d0bf010f5cb9ce5a03e39702';

abstract class _$TrafficPolicyController extends $AsyncNotifier<TrafficPolicy> {
  FutureOr<TrafficPolicy> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<TrafficPolicy>, TrafficPolicy>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<TrafficPolicy>, TrafficPolicy>,
              AsyncValue<TrafficPolicy>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Null where nothing ticks, so a widget test holds no hourly timer.

@ProviderFor(ruleSourceTick)
final ruleSourceTickProvider = RuleSourceTickProvider._();

/// Null where nothing ticks, so a widget test holds no hourly timer.

final class RuleSourceTickProvider
    extends $FunctionalProvider<Duration?, Duration?, Duration?>
    with $Provider<Duration?> {
  /// Null where nothing ticks, so a widget test holds no hourly timer.
  RuleSourceTickProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleSourceTickProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleSourceTickHash();

  @$internal
  @override
  $ProviderElement<Duration?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration? create(Ref ref) {
    return ruleSourceTick(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration?>(value),
    );
  }
}

String _$ruleSourceTickHash() => r'494ffd341d8bed0b567e4d694ed0b35755195722';

@ProviderFor(hostResolver)
final hostResolverProvider = HostResolverProvider._();

final class HostResolverProvider
    extends $FunctionalProvider<HostResolver, HostResolver, HostResolver>
    with $Provider<HostResolver> {
  HostResolverProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'hostResolverProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$hostResolverHash();

  @$internal
  @override
  $ProviderElement<HostResolver> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  HostResolver create(Ref ref) {
    return hostResolver(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(HostResolver value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<HostResolver>(value),
    );
  }
}

String _$hostResolverHash() => r'42cad71ae85c4aa700b54c546fe9fe1016fff456';

/// Synchronous: the config is built on the way into `start`. Off the desktop a
/// kill switch mode from a Windows backup reads as off.

@ProviderFor(standardTrafficPolicy)
final standardTrafficPolicyProvider = StandardTrafficPolicyProvider._();

/// Synchronous: the config is built on the way into `start`. Off the desktop a
/// kill switch mode from a Windows backup reads as off.

final class StandardTrafficPolicyProvider
    extends $FunctionalProvider<TrafficPolicy, TrafficPolicy, TrafficPolicy>
    with $Provider<TrafficPolicy> {
  /// Synchronous: the config is built on the way into `start`. Off the desktop a
  /// kill switch mode from a Windows backup reads as off.
  StandardTrafficPolicyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'standardTrafficPolicyProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$standardTrafficPolicyHash();

  @$internal
  @override
  $ProviderElement<TrafficPolicy> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TrafficPolicy create(Ref ref) {
    return standardTrafficPolicy(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TrafficPolicy value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TrafficPolicy>(value),
    );
  }
}

String _$standardTrafficPolicyHash() =>
    r'115e4ed5bb0ecf0dd2577e21b5c98b2eb21c54fb';

/// The policy a session on the chosen server runs under, its profile in place.

@ProviderFor(activeTrafficPolicy)
final activeTrafficPolicyProvider = ActiveTrafficPolicyProvider._();

/// The policy a session on the chosen server runs under, its profile in place.

final class ActiveTrafficPolicyProvider
    extends $FunctionalProvider<TrafficPolicy, TrafficPolicy, TrafficPolicy>
    with $Provider<TrafficPolicy> {
  /// The policy a session on the chosen server runs under, its profile in place.
  ActiveTrafficPolicyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeTrafficPolicyProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeTrafficPolicyHash();

  @$internal
  @override
  $ProviderElement<TrafficPolicy> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TrafficPolicy create(Ref ref) {
    return activeTrafficPolicy(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TrafficPolicy value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TrafficPolicy>(value),
    );
  }
}

String _$activeTrafficPolicyHash() =>
    r'b64f1f30c8c2e66bfe3f198323c7ee045bb9b65f';

/// Whether the stored settings a session is built from were read, or failed to
/// be: until then the standard ones or empty ones stand in.

@ProviderFor(sessionSettingsRead)
final sessionSettingsReadProvider = SessionSettingsReadProvider._();

/// Whether the stored settings a session is built from were read, or failed to
/// be: until then the standard ones or empty ones stand in.

final class SessionSettingsReadProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the stored settings a session is built from were read, or failed to
  /// be: until then the standard ones or empty ones stand in.
  SessionSettingsReadProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionSettingsReadProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionSettingsReadHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return sessionSettingsRead(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sessionSettingsReadHash() =>
    r'9342a0bac4530dd9e1ddf966eb8ed57d484bb898';

/// [activeTrafficPolicy] for a server that need not be the chosen one.

@ProviderFor(serverTrafficPolicy)
final serverTrafficPolicyProvider = ServerTrafficPolicyFamily._();

/// [activeTrafficPolicy] for a server that need not be the chosen one.

final class ServerTrafficPolicyProvider
    extends $FunctionalProvider<TrafficPolicy, TrafficPolicy, TrafficPolicy>
    with $Provider<TrafficPolicy> {
  /// [activeTrafficPolicy] for a server that need not be the chosen one.
  ServerTrafficPolicyProvider._({
    required ServerTrafficPolicyFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'serverTrafficPolicyProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$serverTrafficPolicyHash();

  @override
  String toString() {
    return r'serverTrafficPolicyProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<TrafficPolicy> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TrafficPolicy create(Ref ref) {
    final argument = this.argument as String;
    return serverTrafficPolicy(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TrafficPolicy value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TrafficPolicy>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ServerTrafficPolicyProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$serverTrafficPolicyHash() =>
    r'bca61194fc90ef0bf35ba33b79697990b3f03f51';

/// [activeTrafficPolicy] for a server that need not be the chosen one.

final class ServerTrafficPolicyFamily extends $Family
    with $FunctionalFamilyOverride<TrafficPolicy, String> {
  ServerTrafficPolicyFamily._()
    : super(
        retry: null,
        name: r'serverTrafficPolicyProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// [activeTrafficPolicy] for a server that need not be the chosen one.

  ServerTrafficPolicyProvider call(String serverId) =>
      ServerTrafficPolicyProvider._(argument: serverId, from: this);

  @override
  String toString() => r'serverTrafficPolicyProvider';
}

/// What the settings screens show and change: the standard policy, or the
/// profile being edited over it. Null while the policy loads.

@ProviderFor(editedTrafficPolicy)
final editedTrafficPolicyProvider = EditedTrafficPolicyProvider._();

/// What the settings screens show and change: the standard policy, or the
/// profile being edited over it. Null while the policy loads.

final class EditedTrafficPolicyProvider
    extends $FunctionalProvider<TrafficPolicy?, TrafficPolicy?, TrafficPolicy?>
    with $Provider<TrafficPolicy?> {
  /// What the settings screens show and change: the standard policy, or the
  /// profile being edited over it. Null while the policy loads.
  EditedTrafficPolicyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'editedTrafficPolicyProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$editedTrafficPolicyHash();

  @$internal
  @override
  $ProviderElement<TrafficPolicy?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TrafficPolicy? create(Ref ref) {
    return editedTrafficPolicy(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TrafficPolicy? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TrafficPolicy?>(value),
    );
  }
}

String _$editedTrafficPolicyHash() =>
    r'60de50f25e89fc4bd72ebdcbd1e3d06938bd9a68';

/// The policy an edit meant for [target] meets. A profile that is gone reads
/// as the standard settings, and the edit itself is refused.

@ProviderFor(targetTrafficPolicy)
final targetTrafficPolicyProvider = TargetTrafficPolicyFamily._();

/// The policy an edit meant for [target] meets. A profile that is gone reads
/// as the standard settings, and the edit itself is refused.

final class TargetTrafficPolicyProvider
    extends $FunctionalProvider<TrafficPolicy?, TrafficPolicy?, TrafficPolicy?>
    with $Provider<TrafficPolicy?> {
  /// The policy an edit meant for [target] meets. A profile that is gone reads
  /// as the standard settings, and the edit itself is refused.
  TargetTrafficPolicyProvider._({
    required TargetTrafficPolicyFamily super.from,
    required SettingsTarget super.argument,
  }) : super(
         retry: null,
         name: r'targetTrafficPolicyProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$targetTrafficPolicyHash();

  @override
  String toString() {
    return r'targetTrafficPolicyProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<TrafficPolicy?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TrafficPolicy? create(Ref ref) {
    final argument = this.argument as SettingsTarget;
    return targetTrafficPolicy(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TrafficPolicy? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TrafficPolicy?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is TargetTrafficPolicyProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$targetTrafficPolicyHash() =>
    r'804a8c80a24c3abbd4e2899e06150fb83f845d95';

/// The policy an edit meant for [target] meets. A profile that is gone reads
/// as the standard settings, and the edit itself is refused.

final class TargetTrafficPolicyFamily extends $Family
    with $FunctionalFamilyOverride<TrafficPolicy?, SettingsTarget> {
  TargetTrafficPolicyFamily._()
    : super(
        retry: null,
        name: r'targetTrafficPolicyProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// The policy an edit meant for [target] meets. A profile that is gone reads
  /// as the standard settings, and the edit itself is refused.

  TargetTrafficPolicyProvider call(SettingsTarget target) =>
      TargetTrafficPolicyProvider._(argument: target, from: this);

  @override
  String toString() => r'targetTrafficPolicyProvider';
}

/// [editedTrafficPolicy] with what its resolver rules send past the tunnel, for
/// a screen that says where a name goes.

@ProviderFor(decidingTrafficPolicy)
final decidingTrafficPolicyProvider = DecidingTrafficPolicyProvider._();

/// [editedTrafficPolicy] with what its resolver rules send past the tunnel, for
/// a screen that says where a name goes.

final class DecidingTrafficPolicyProvider
    extends $FunctionalProvider<TrafficPolicy?, TrafficPolicy?, TrafficPolicy?>
    with $Provider<TrafficPolicy?> {
  /// [editedTrafficPolicy] with what its resolver rules send past the tunnel, for
  /// a screen that says where a name goes.
  DecidingTrafficPolicyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'decidingTrafficPolicyProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$decidingTrafficPolicyHash();

  @$internal
  @override
  $ProviderElement<TrafficPolicy?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TrafficPolicy? create(Ref ref) {
    return decidingTrafficPolicy(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TrafficPolicy? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TrafficPolicy?>(value),
    );
  }
}

String _$decidingTrafficPolicyHash() =>
    r'd1b97afbf3bd1c32d58a3d108a9833288c4811a7';

/// What the resolver rules being edited send past the tunnel of their own.

@ProviderFor(actingResolverDirections)
final actingResolverDirectionsProvider = ActingResolverDirectionsProvider._();

/// What the resolver rules being edited send past the tunnel of their own.

final class ActingResolverDirectionsProvider
    extends
        $FunctionalProvider<
          List<TrafficRule>,
          List<TrafficRule>,
          List<TrafficRule>
        >
    with $Provider<List<TrafficRule>> {
  /// What the resolver rules being edited send past the tunnel of their own.
  ActingResolverDirectionsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'actingResolverDirectionsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$actingResolverDirectionsHash();

  @$internal
  @override
  $ProviderElement<List<TrafficRule>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  List<TrafficRule> create(Ref ref) {
    return actingResolverDirections(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<TrafficRule> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<TrafficRule>>(value),
    );
  }
}

String _$actingResolverDirectionsHash() =>
    r'39f39d586f7c4f6071576481d06f5e13268f3604';

/// The including list the kill switch holds alone, kept alive like the setting
/// that reads it. The driver's status is a call to the service, so it is asked
/// only while there is a list. Null until the settings and the driver answer.

@ProviderFor(killSwitchChosenApps)
final killSwitchChosenAppsProvider = KillSwitchChosenAppsProvider._();

/// The including list the kill switch holds alone, kept alive like the setting
/// that reads it. The driver's status is a call to the service, so it is asked
/// only while there is a list. Null until the settings and the driver answer.

final class KillSwitchChosenAppsProvider
    extends $FunctionalProvider<List<String>?, List<String>?, List<String>?>
    with $Provider<List<String>?> {
  /// The including list the kill switch holds alone, kept alive like the setting
  /// that reads it. The driver's status is a call to the service, so it is asked
  /// only while there is a list. Null until the settings and the driver answer.
  KillSwitchChosenAppsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'killSwitchChosenAppsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$killSwitchChosenAppsHash();

  @$internal
  @override
  $ProviderElement<List<String>?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  List<String>? create(Ref ref) {
    return killSwitchChosenApps(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>?>(value),
    );
  }
}

String _$killSwitchChosenAppsHash() =>
    r'e7078ede8069f3ea2f21d9d00cae29e48e0b8a71';
