// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'servers_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ServersController)
final serversControllerProvider = ServersControllerProvider._();

final class ServersControllerProvider
    extends $AsyncNotifierProvider<ServersController, ServersState> {
  ServersControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serversControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serversControllerHash();

  @$internal
  @override
  ServersController create() => ServersController();
}

String _$serversControllerHash() => r'5be391ae9290dfc1b48ce13ba654b1186ac24c34';

abstract class _$ServersController extends $AsyncNotifier<ServersState> {
  FutureOr<ServersState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<ServersState>, ServersState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<ServersState>, ServersState>,
              AsyncValue<ServersState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(activeServer)
final activeServerProvider = ActiveServerProvider._();

final class ActiveServerProvider
    extends $FunctionalProvider<Server?, Server?, Server?>
    with $Provider<Server?> {
  ActiveServerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeServerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeServerHash();

  @$internal
  @override
  $ProviderElement<Server?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Server? create(Ref ref) {
    return activeServer(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Server? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Server?>(value),
    );
  }
}

String _$activeServerHash() => r'63d18a639b8bc75dffabc335a71c3bbf39cd43e7';

/// What the next session raises, null without a server or a protocol in it.

@ProviderFor(activeProtocol)
final activeProtocolProvider = ActiveProtocolProvider._();

/// What the next session raises, null without a server or a protocol in it.

final class ActiveProtocolProvider
    extends $FunctionalProvider<VpnProtocol?, VpnProtocol?, VpnProtocol?>
    with $Provider<VpnProtocol?> {
  /// What the next session raises, null without a server or a protocol in it.
  ActiveProtocolProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeProtocolProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeProtocolHash();

  @$internal
  @override
  $ProviderElement<VpnProtocol?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  VpnProtocol? create(Ref ref) {
    return activeProtocol(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(VpnProtocol? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<VpnProtocol?>(value),
    );
  }
}

String _$activeProtocolHash() => r'4b7bb34e304d686b31881b6b16c5df2ad2aa20b9';

@ProviderFor(serverById)
final serverByIdProvider = ServerByIdFamily._();

final class ServerByIdProvider
    extends $FunctionalProvider<Server?, Server?, Server?>
    with $Provider<Server?> {
  ServerByIdProvider._({
    required ServerByIdFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'serverByIdProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$serverByIdHash();

  @override
  String toString() {
    return r'serverByIdProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<Server?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Server? create(Ref ref) {
    final argument = this.argument as String;
    return serverById(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Server? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Server?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ServerByIdProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$serverByIdHash() => r'cb24a7514d7e94ed2942859a5ae8880aa2c92780';

final class ServerByIdFamily extends $Family
    with $FunctionalFamilyOverride<Server?, String> {
  ServerByIdFamily._()
    : super(
        retry: null,
        name: r'serverByIdProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  ServerByIdProvider call(String id) =>
      ServerByIdProvider._(argument: id, from: this);

  @override
  String toString() => r'serverByIdProvider';
}

@ProviderFor(localSessionActive)
final localSessionActiveProvider = LocalSessionActiveProvider._();

final class LocalSessionActiveProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  LocalSessionActiveProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'localSessionActiveProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$localSessionActiveHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return localSessionActive(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$localSessionActiveHash() =>
    r'a578a74074650dc21ce9062f345d1d4fec544062';

/// Android only. Separate from the switch below so tests can run off a phone.

@ProviderFor(localSessionEngine)
final localSessionEngineProvider = LocalSessionEngineProvider._();

/// Android only. Separate from the switch below so tests can run off a phone.

final class LocalSessionEngineProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Android only. Separate from the switch below so tests can run off a phone.
  LocalSessionEngineProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'localSessionEngineProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$localSessionEngineHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return localSessionEngine(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$localSessionEngineHash() =>
    r'e8b591d0c5e82d668294fd4adaa8906f69d94d83';

/// Needs the bypass on too: the session is nothing but the bypass.

@ProviderFor(localSessionSupported)
final localSessionSupportedProvider = LocalSessionSupportedProvider._();

/// Needs the bypass on too: the session is nothing but the bypass.

final class LocalSessionSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Needs the bypass on too: the session is nothing but the bypass.
  LocalSessionSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'localSessionSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$localSessionSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return localSessionSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$localSessionSupportedHash() =>
    r'a6fa21e08ac1597acd3b6d0914d0792c18b2838f';

/// Null once either is gone, which such a screen answers with
/// `MissingServerScreen`.

@ProviderFor(tunnelContainer)
final tunnelContainerProvider = TunnelContainerFamily._();

/// Null once either is gone, which such a screen answers with
/// `MissingServerScreen`.

final class TunnelContainerProvider
    extends
        $FunctionalProvider<
          ({ContainerConfig container, Server server})?,
          ({ContainerConfig container, Server server})?,
          ({ContainerConfig container, Server server})?
        >
    with $Provider<({ContainerConfig container, Server server})?> {
  /// Null once either is gone, which such a screen answers with
  /// `MissingServerScreen`.
  TunnelContainerProvider._({
    required TunnelContainerFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'tunnelContainerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$tunnelContainerHash();

  @override
  String toString() {
    return r'tunnelContainerProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<({ContainerConfig container, Server server})?>
  $createElement($ProviderPointer pointer) => $ProviderElement(pointer);

  @override
  ({ContainerConfig container, Server server})? create(Ref ref) {
    final argument = this.argument as (String, String);
    return tunnelContainer(ref, argument.$1, argument.$2);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(
    ({ContainerConfig container, Server server})? value,
  ) {
    return $ProviderOverride(
      origin: this,
      providerOverride:
          $SyncValueProvider<({ContainerConfig container, Server server})?>(
            value,
          ),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is TunnelContainerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$tunnelContainerHash() => r'af15dbccfa59593d8b03ef627a1ad1bb84a61200';

/// Null once either is gone, which such a screen answers with
/// `MissingServerScreen`.

final class TunnelContainerFamily extends $Family
    with
        $FunctionalFamilyOverride<
          ({ContainerConfig container, Server server})?,
          (String, String)
        > {
  TunnelContainerFamily._()
    : super(
        retry: null,
        name: r'tunnelContainerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Null once either is gone, which such a screen answers with
  /// `MissingServerScreen`.

  TunnelContainerProvider call(String serverId, String containerName) =>
      TunnelContainerProvider._(
        argument: (serverId, containerName),
        from: this,
      );

  @override
  String toString() => r'tunnelContainerProvider';
}
