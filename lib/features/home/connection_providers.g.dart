// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'connection_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// How long a stop is waited on before the tunnel is taken as down anyway.

@ProviderFor(disconnectTimeout)
final disconnectTimeoutProvider = DisconnectTimeoutProvider._();

/// How long a stop is waited on before the tunnel is taken as down anyway.

final class DisconnectTimeoutProvider
    extends $FunctionalProvider<Duration, Duration, Duration>
    with $Provider<Duration> {
  /// How long a stop is waited on before the tunnel is taken as down anyway.
  DisconnectTimeoutProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'disconnectTimeoutProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$disconnectTimeoutHash();

  @$internal
  @override
  $ProviderElement<Duration> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration create(Ref ref) {
    return disconnectTimeout(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration>(value),
    );
  }
}

String _$disconnectTimeoutHash() => r'cb919c068133f22cfbaa80907694d8ea7ae36297';

/// The config for the next connection. Null with no server, a failure when the
/// server has nothing this port can raise a tunnel with.

@ProviderFor(activeTunnelConfig)
final activeTunnelConfigProvider = ActiveTunnelConfigProvider._();

/// The config for the next connection. Null with no server, a failure when the
/// server has nothing this port can raise a tunnel with.

final class ActiveTunnelConfigProvider
    extends
        $FunctionalProvider<
          Result<Map<String, Object?>>?,
          Result<Map<String, Object?>>?,
          Result<Map<String, Object?>>?
        >
    with $Provider<Result<Map<String, Object?>>?> {
  /// The config for the next connection. Null with no server, a failure when the
  /// server has nothing this port can raise a tunnel with.
  ActiveTunnelConfigProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeTunnelConfigProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeTunnelConfigHash();

  @$internal
  @override
  $ProviderElement<Result<Map<String, Object?>>?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Result<Map<String, Object?>>? create(Ref ref) {
    return activeTunnelConfig(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Result<Map<String, Object?>>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Result<Map<String, Object?>>?>(
        value,
      ),
    );
  }
}

String _$activeTunnelConfigHash() =>
    r'b62ce5af2a748700ae50fcd0ffb77c4588d712dd';

/// [activeTunnelConfig] with [unstored] in place of what is stored: a draft is
/// offered to the live session before it is written. Its own provider, so the
/// settings it watches subscribe it rather than the caller.

@ProviderFor(draftTunnelConfig)
final draftTunnelConfigProvider = DraftTunnelConfigFamily._();

/// [activeTunnelConfig] with [unstored] in place of what is stored: a draft is
/// offered to the live session before it is written. Its own provider, so the
/// settings it watches subscribe it rather than the caller.

final class DraftTunnelConfigProvider
    extends
        $FunctionalProvider<
          Result<Map<String, Object?>>?,
          Result<Map<String, Object?>>?,
          Result<Map<String, Object?>>?
        >
    with $Provider<Result<Map<String, Object?>>?> {
  /// [activeTunnelConfig] with [unstored] in place of what is stored: a draft is
  /// offered to the live session before it is written. Its own provider, so the
  /// settings it watches subscribe it rather than the caller.
  DraftTunnelConfigProvider._({
    required DraftTunnelConfigFamily super.from,
    required UnstoredSettings super.argument,
  }) : super(
         retry: null,
         name: r'draftTunnelConfigProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$draftTunnelConfigHash();

  @override
  String toString() {
    return r'draftTunnelConfigProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<Result<Map<String, Object?>>?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Result<Map<String, Object?>>? create(Ref ref) {
    final argument = this.argument as UnstoredSettings;
    return draftTunnelConfig(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Result<Map<String, Object?>>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Result<Map<String, Object?>>?>(
        value,
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is DraftTunnelConfigProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$draftTunnelConfigHash() => r'fa7a970394fab1b99a08076ccd50c90bdca43da0';

/// [activeTunnelConfig] with [unstored] in place of what is stored: a draft is
/// offered to the live session before it is written. Its own provider, so the
/// settings it watches subscribe it rather than the caller.

final class DraftTunnelConfigFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Result<Map<String, Object?>>?,
          UnstoredSettings
        > {
  DraftTunnelConfigFamily._()
    : super(
        retry: null,
        name: r'draftTunnelConfigProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// [activeTunnelConfig] with [unstored] in place of what is stored: a draft is
  /// offered to the live session before it is written. Its own provider, so the
  /// settings it watches subscribe it rather than the caller.

  DraftTunnelConfigProvider call(UnstoredSettings unstored) =>
      DraftTunnelConfigProvider._(argument: unstored, from: this);

  @override
  String toString() => r'draftTunnelConfigProvider';
}

/// The terms of the session up or of the last one: read again on a rebuild,
/// they would make the config look drifted.

@ProviderFor(SessionTermsController)
final sessionTermsControllerProvider = SessionTermsControllerProvider._();

/// The terms of the session up or of the last one: read again on a rebuild,
/// they would make the config look drifted.
final class SessionTermsControllerProvider
    extends $NotifierProvider<SessionTermsController, SessionTerms> {
  /// The terms of the session up or of the last one: read again on a rebuild,
  /// they would make the config look drifted.
  SessionTermsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionTermsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionTermsControllerHash();

  @$internal
  @override
  SessionTermsController create() => SessionTermsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SessionTerms value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SessionTerms>(value),
    );
  }
}

String _$sessionTermsControllerHash() =>
    r'a85874706c48af1a38e95d6dbf28bb823d7b4bfd';

/// The terms of the session up or of the last one: read again on a rebuild,
/// they would make the config look drifted.

abstract class _$SessionTermsController extends $Notifier<SessionTerms> {
  SessionTerms build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SessionTerms, SessionTerms>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SessionTerms, SessionTerms>,
              SessionTerms,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The server a chain set out from, while its session stands on another one.

@ProviderFor(sessionAnchor)
final sessionAnchorProvider = SessionAnchorProvider._();

/// The server a chain set out from, while its session stands on another one.

final class SessionAnchorProvider
    extends $FunctionalProvider<Server?, Server?, Server?>
    with $Provider<Server?> {
  /// The server a chain set out from, while its session stands on another one.
  SessionAnchorProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionAnchorProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionAnchorHash();

  @$internal
  @override
  $ProviderElement<Server?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Server? create(Ref ref) {
    return sessionAnchor(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Server? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Server?>(value),
    );
  }
}

String _$sessionAnchorHash() => r'81b52a67fb5981f848098fcd54db39968b816d05';

@ProviderFor(sessionAnswers)
final sessionAnswersProvider = SessionAnswersProvider._();

final class SessionAnswersProvider
    extends
        $FunctionalProvider<
          Map<String, Duration>?,
          Map<String, Duration>?,
          Map<String, Duration>?
        >
    with $Provider<Map<String, Duration>?> {
  SessionAnswersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionAnswersProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionAnswersHash();

  @$internal
  @override
  $ProviderElement<Map<String, Duration>?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Map<String, Duration>? create(Ref ref) {
    return sessionAnswers(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, Duration>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, Duration>?>(value),
    );
  }
}

String _$sessionAnswersHash() => r'd0377032abf48e9f44ed918606cb5802f9682a94';

/// Separate from [activeTunnelConfig], which the drift notice compares against.
/// Not kept alive, as the drawn port is a part of the key.

@ProviderFor(variantTunnelConfig)
final variantTunnelConfigProvider = VariantTunnelConfigFamily._();

/// Separate from [activeTunnelConfig], which the drift notice compares against.
/// Not kept alive, as the drawn port is a part of the key.

final class VariantTunnelConfigProvider
    extends
        $FunctionalProvider<
          Result<Map<String, Object?>>?,
          Result<Map<String, Object?>>?,
          Result<Map<String, Object?>>?
        >
    with $Provider<Result<Map<String, Object?>>?> {
  /// Separate from [activeTunnelConfig], which the drift notice compares against.
  /// Not kept alive, as the drawn port is a part of the key.
  VariantTunnelConfigProvider._({
    required VariantTunnelConfigFamily super.from,
    required (ConnectionVariant, {String? anchorServerId}) super.argument,
  }) : super(
         retry: null,
         name: r'variantTunnelConfigProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$variantTunnelConfigHash();

  @override
  String toString() {
    return r'variantTunnelConfigProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<Result<Map<String, Object?>>?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Result<Map<String, Object?>>? create(Ref ref) {
    final argument =
        this.argument as (ConnectionVariant, {String? anchorServerId});
    return variantTunnelConfig(
      ref,
      argument.$1,
      anchorServerId: argument.anchorServerId,
    );
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Result<Map<String, Object?>>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Result<Map<String, Object?>>?>(
        value,
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is VariantTunnelConfigProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$variantTunnelConfigHash() =>
    r'7f9d624a0c25dc7558b38aeb57196ff440b58ba3';

/// Separate from [activeTunnelConfig], which the drift notice compares against.
/// Not kept alive, as the drawn port is a part of the key.

final class VariantTunnelConfigFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Result<Map<String, Object?>>?,
          (ConnectionVariant, {String? anchorServerId})
        > {
  VariantTunnelConfigFamily._()
    : super(
        retry: null,
        name: r'variantTunnelConfigProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Separate from [activeTunnelConfig], which the drift notice compares against.
  /// Not kept alive, as the drawn port is a part of the key.

  VariantTunnelConfigProvider call(
    ConnectionVariant variant, {
    String? anchorServerId,
  }) => VariantTunnelConfigProvider._(
    argument: (variant, anchorServerId: anchorServerId),
    from: this,
  );

  @override
  String toString() => r'variantTunnelConfigProvider';
}

/// Whether the server issued a second-family address, asked of the config so a
/// server patched by hand answers truthfully.

@ProviderFor(ipv6AddressIssued)
final ipv6AddressIssuedProvider = Ipv6AddressIssuedProvider._();

/// Whether the server issued a second-family address, asked of the config so a
/// server patched by hand answers truthfully.

final class Ipv6AddressIssuedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the server issued a second-family address, asked of the config so a
  /// server patched by hand answers truthfully.
  Ipv6AddressIssuedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ipv6AddressIssuedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ipv6AddressIssuedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return ipv6AddressIssued(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$ipv6AddressIssuedHash() => r'20f2a74f9c68591952f181b34ff82ed987220a28';

/// The config the live session carries, as far as this window can vouch for
/// it: the one it raised or last sent, else the next connection's while the
/// platform's digest matches. The platform's digest wins over the window's.

@ProviderFor(liveSessionConfig)
final liveSessionConfigProvider = LiveSessionConfigProvider._();

/// The config the live session carries, as far as this window can vouch for
/// it: the one it raised or last sent, else the next connection's while the
/// platform's digest matches. The platform's digest wins over the window's.

final class LiveSessionConfigProvider
    extends
        $FunctionalProvider<
          LiveSessionConfig,
          LiveSessionConfig,
          LiveSessionConfig
        >
    with $Provider<LiveSessionConfig> {
  /// The config the live session carries, as far as this window can vouch for
  /// it: the one it raised or last sent, else the next connection's while the
  /// platform's digest matches. The platform's digest wins over the window's.
  LiveSessionConfigProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'liveSessionConfigProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$liveSessionConfigHash();

  @$internal
  @override
  $ProviderElement<LiveSessionConfig> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  LiveSessionConfig create(Ref ref) {
    return liveSessionConfig(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LiveSessionConfig value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LiveSessionConfig>(value),
    );
  }
}

String _$liveSessionConfigHash() => r'44778d4c49b54514f1d02bc8c65a276c82f3c66e';

/// What the session does with the second family, read off the routes and
/// address it carries: a live edit it refused, or a fallback onto another
/// server, leaves it running otherwise than the setting says.

@ProviderFor(ipv6InEffect)
final ipv6InEffectProvider = Ipv6InEffectProvider._();

/// What the session does with the second family, read off the routes and
/// address it carries: a live edit it refused, or a fallback onto another
/// server, leaves it running otherwise than the setting says.

final class Ipv6InEffectProvider
    extends $FunctionalProvider<Ipv6InEffect, Ipv6InEffect, Ipv6InEffect>
    with $Provider<Ipv6InEffect> {
  /// What the session does with the second family, read off the routes and
  /// address it carries: a live edit it refused, or a fallback onto another
  /// server, leaves it running otherwise than the setting says.
  Ipv6InEffectProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ipv6InEffectProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ipv6InEffectHash();

  @$internal
  @override
  $ProviderElement<Ipv6InEffect> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Ipv6InEffect create(Ref ref) {
    return ipv6InEffect(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Ipv6InEffect value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Ipv6InEffect>(value),
    );
  }
}

String _$ipv6InEffectHash() => r'680c9b9e9885b9ca17d7775c610accbf3af38e84';

/// The live session's protocol, else the chosen server's: a session raised by
/// the fallback on another server is that server's.

@ProviderFor(sessionRunsInSystem)
final sessionRunsInSystemProvider = SessionRunsInSystemProvider._();

/// The live session's protocol, else the chosen server's: a session raised by
/// the fallback on another server is that server's.

final class SessionRunsInSystemProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// The live session's protocol, else the chosen server's: a session raised by
  /// the fallback on another server is that server's.
  SessionRunsInSystemProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionRunsInSystemProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionRunsInSystemHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return sessionRunsInSystem(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sessionRunsInSystemHash() =>
    r'7e7e3e7ef711886421c46896da8c6cd0e871af9c';

/// XRay is issued no address of the family at all, which a patch does not
/// change, unlike a WireGuard server short of one.

@ProviderFor(activeServerOnXray)
final activeServerOnXrayProvider = ActiveServerOnXrayProvider._();

/// XRay is issued no address of the family at all, which a patch does not
/// change, unlike a WireGuard server short of one.

final class ActiveServerOnXrayProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// XRay is issued no address of the family at all, which a patch does not
  /// change, unlike a WireGuard server short of one.
  ActiveServerOnXrayProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeServerOnXrayProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeServerOnXrayHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return activeServerOnXray(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$activeServerOnXrayHash() =>
    r'61f409fb4d08b63b15cfbb1a176c9fb5b86cdf97';

/// [ConnectionStateController.carries] for a widget. A session nobody names is
/// taken for the chosen server's.

@ProviderFor(tunnelCarries)
final tunnelCarriesProvider = TunnelCarriesFamily._();

/// [ConnectionStateController.carries] for a widget. A session nobody names is
/// taken for the chosen server's.

final class TunnelCarriesProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// [ConnectionStateController.carries] for a widget. A session nobody names is
  /// taken for the chosen server's.
  TunnelCarriesProvider._({
    required TunnelCarriesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'tunnelCarriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$tunnelCarriesHash();

  @override
  String toString() {
    return r'tunnelCarriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    final argument = this.argument as String;
    return tunnelCarries(ref, argument);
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
    return other is TunnelCarriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$tunnelCarriesHash() => r'9b2514203e5f0087fb6c03341a880ef2c3b39c7f';

/// [ConnectionStateController.carries] for a widget. A session nobody names is
/// taken for the chosen server's.

final class TunnelCarriesFamily extends $Family
    with $FunctionalFamilyOverride<bool, String> {
  TunnelCarriesFamily._()
    : super(
        retry: null,
        name: r'tunnelCarriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// [ConnectionStateController.carries] for a widget. A session nobody names is
  /// taken for the chosen server's.

  TunnelCarriesProvider call(String serverId) =>
      TunnelCarriesProvider._(argument: serverId, from: this);

  @override
  String toString() => r'tunnelCarriesProvider';
}

/// The container of [serverId] the tunnel rides, null while it rides none. A
/// session that names none is taken for the server's default one.

@ProviderFor(carriedContainer)
final carriedContainerProvider = CarriedContainerFamily._();

/// The container of [serverId] the tunnel rides, null while it rides none. A
/// session that names none is taken for the server's default one.

final class CarriedContainerProvider
    extends $FunctionalProvider<String?, String?, String?>
    with $Provider<String?> {
  /// The container of [serverId] the tunnel rides, null while it rides none. A
  /// session that names none is taken for the server's default one.
  CarriedContainerProvider._({
    required CarriedContainerFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'carriedContainerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$carriedContainerHash();

  @override
  String toString() {
    return r'carriedContainerProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String? create(Ref ref) {
    final argument = this.argument as String;
    return carriedContainer(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is CarriedContainerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$carriedContainerHash() => r'51b4e57c8e4e0b3f891a6fb116eb5d7c4a4e22a9';

/// The container of [serverId] the tunnel rides, null while it rides none. A
/// session that names none is taken for the server's default one.

final class CarriedContainerFamily extends $Family
    with $FunctionalFamilyOverride<String?, String> {
  CarriedContainerFamily._()
    : super(
        retry: null,
        name: r'carriedContainerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The container of [serverId] the tunnel rides, null while it rides none. A
  /// session that names none is taken for the server's default one.

  CarriedContainerProvider call(String serverId) =>
      CarriedContainerProvider._(argument: serverId, from: this);

  @override
  String toString() => r'carriedContainerProvider';
}

@ProviderFor(tunnelCarriesContainer)
final tunnelCarriesContainerProvider = TunnelCarriesContainerFamily._();

final class TunnelCarriesContainerProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  TunnelCarriesContainerProvider._({
    required TunnelCarriesContainerFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'tunnelCarriesContainerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$tunnelCarriesContainerHash();

  @override
  String toString() {
    return r'tunnelCarriesContainerProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    final argument = this.argument as (String, String);
    return tunnelCarriesContainer(ref, argument.$1, argument.$2);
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
    return other is TunnelCarriesContainerProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$tunnelCarriesContainerHash() =>
    r'dd9442c46a45c14f9df88d4e069b4b36cf933717';

final class TunnelCarriesContainerFamily extends $Family
    with $FunctionalFamilyOverride<bool, (String, String)> {
  TunnelCarriesContainerFamily._()
    : super(
        retry: null,
        name: r'tunnelCarriesContainerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  TunnelCarriesContainerProvider call(String serverId, String containerName) =>
      TunnelCarriesContainerProvider._(
        argument: (serverId, containerName),
        from: this,
      );

  @override
  String toString() => r'tunnelCarriesContainerProvider';
}

/// Asked of the config rather than the setting alone: a config that names its
/// own addresses is left as it is.

@ProviderFor(ipv6LeavesTheTunnel)
final ipv6LeavesTheTunnelProvider = Ipv6LeavesTheTunnelProvider._();

/// Asked of the config rather than the setting alone: a config that names its
/// own addresses is left as it is.

final class Ipv6LeavesTheTunnelProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Asked of the config rather than the setting alone: a config that names its
  /// own addresses is left as it is.
  Ipv6LeavesTheTunnelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ipv6LeavesTheTunnelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ipv6LeavesTheTunnelHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return ipv6LeavesTheTunnel(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$ipv6LeavesTheTunnelHash() =>
    r'3c955bc414b11edc1954d81d3296864551e7acc8';

/// Whether the session routes IPv6 into the tunnel: the family then has
/// somewhere to go, so a tunnel with no named rule into it is still not idle.

@ProviderFor(ipv6EntersTheTunnel)
final ipv6EntersTheTunnelProvider = Ipv6EntersTheTunnelProvider._();

/// Whether the session routes IPv6 into the tunnel: the family then has
/// somewhere to go, so a tunnel with no named rule into it is still not idle.

final class Ipv6EntersTheTunnelProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the session routes IPv6 into the tunnel: the family then has
  /// somewhere to go, so a tunnel with no named rule into it is still not idle.
  Ipv6EntersTheTunnelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ipv6EntersTheTunnelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ipv6EntersTheTunnelHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return ipv6EntersTheTunnel(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$ipv6EntersTheTunnelHash() =>
    r'8b4fb0d49fc0e2aa189054ee52a4550c6c7f0df2';

/// The rules the default container's config arrived under. A fallback on
/// another container reads that one's.

@ProviderFor(activeKeyBoundRules)
final activeKeyBoundRulesProvider = ActiveKeyBoundRulesProvider._();

/// The rules the default container's config arrived under. A fallback on
/// another container reads that one's.

final class ActiveKeyBoundRulesProvider
    extends $FunctionalProvider<KeyBoundRules, KeyBoundRules, KeyBoundRules>
    with $Provider<KeyBoundRules> {
  /// The rules the default container's config arrived under. A fallback on
  /// another container reads that one's.
  ActiveKeyBoundRulesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'activeKeyBoundRulesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$activeKeyBoundRulesHash();

  @$internal
  @override
  $ProviderElement<KeyBoundRules> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  KeyBoundRules create(Ref ref) {
    return activeKeyBoundRules(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(KeyBoundRules value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<KeyBoundRules>(value),
    );
  }
}

String _$activeKeyBoundRulesHash() =>
    r'a71d2e2abde7168a0d4dc1a563fb08edf87b1625';

/// The device rules over the subscription's set, with the key's laid over
/// both. Never what the screens edit or export, which must not include
/// somebody else's rules. A session refused over the set has none of it.

@ProviderFor(effectiveTrafficPolicy)
final effectiveTrafficPolicyProvider = EffectiveTrafficPolicyProvider._();

/// The device rules over the subscription's set, with the key's laid over
/// both. Never what the screens edit or export, which must not include
/// somebody else's rules. A session refused over the set has none of it.

final class EffectiveTrafficPolicyProvider
    extends $FunctionalProvider<TrafficPolicy, TrafficPolicy, TrafficPolicy>
    with $Provider<TrafficPolicy> {
  /// The device rules over the subscription's set, with the key's laid over
  /// both. Never what the screens edit or export, which must not include
  /// somebody else's rules. A session refused over the set has none of it.
  EffectiveTrafficPolicyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'effectiveTrafficPolicyProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$effectiveTrafficPolicyHash();

  @$internal
  @override
  $ProviderElement<TrafficPolicy> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TrafficPolicy create(Ref ref) {
    return effectiveTrafficPolicy(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TrafficPolicy value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TrafficPolicy>(value),
    );
  }
}

String _$effectiveTrafficPolicyHash() =>
    r'd8855ed14ad637ed9b7aacc9a53fbb65d105e0cf';

/// Whether the flow classifier decides this session instead of the interface.

@ProviderFor(classifyingSession)
final classifyingSessionProvider = ClassifyingSessionProvider._();

/// Whether the flow classifier decides this session instead of the interface.

final class ClassifyingSessionProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the flow classifier decides this session instead of the interface.
  ClassifyingSessionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'classifyingSessionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$classifyingSessionHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return classifyingSession(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$classifyingSessionHash() =>
    r'89d0c6ae4031ff84d26855591a4b6794ea82ec5d';

/// The Windows service estimates from the physical link what a WireGuard-family
/// session leaves past the tunnel. XRay and the proxy port get no estimate.

@ProviderFor(bypassEstimateSupported)
final bypassEstimateSupportedProvider = BypassEstimateSupportedProvider._();

/// The Windows service estimates from the physical link what a WireGuard-family
/// session leaves past the tunnel. XRay and the proxy port get no estimate.

final class BypassEstimateSupportedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// The Windows service estimates from the physical link what a WireGuard-family
  /// session leaves past the tunnel. XRay and the proxy port get no estimate.
  BypassEstimateSupportedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'bypassEstimateSupportedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$bypassEstimateSupportedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return bypassEstimateSupported(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$bypassEstimateSupportedHash() =>
    r'4c245786c9da3db4e727c95a61fcfb3dce88e1df';

@ProviderFor(estimatingBypass)
final estimatingBypassProvider = EstimatingBypassProvider._();

final class EstimatingBypassProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  EstimatingBypassProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'estimatingBypassProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$estimatingBypassHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return estimatingBypass(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$estimatingBypassHash() => r'57686d9e42beade3e1390f69a9bd38e704ef6ee1';

/// Whether this session carries anything at all, and whether the answer is the
/// one the policy asked for.

@ProviderFor(unusedTunnel)
final unusedTunnelProvider = UnusedTunnelProvider._();

/// Whether this session carries anything at all, and whether the answer is the
/// one the policy asked for.

final class UnusedTunnelProvider
    extends $FunctionalProvider<UnusedTunnel, UnusedTunnel, UnusedTunnel>
    with $Provider<UnusedTunnel> {
  /// Whether this session carries anything at all, and whether the answer is the
  /// one the policy asked for.
  UnusedTunnelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'unusedTunnelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$unusedTunnelHash();

  @$internal
  @override
  $ProviderElement<UnusedTunnel> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  UnusedTunnel create(Ref ref) {
    return unusedTunnel(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UnusedTunnel value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UnusedTunnel>(value),
    );
  }
}

String _$unusedTunnelHash() => r'3ff4c8fe55b30a8911a8601c808642c6eaf692dc';

/// Whether this session hands the routes to the desktop service, and the DNS
/// restriction of the tunnel service along with them.

@ProviderFor(nameBypassSession)
final nameBypassSessionProvider = NameBypassSessionProvider._();

/// Whether this session hands the routes to the desktop service, and the DNS
/// restriction of the tunnel service along with them.

final class NameBypassSessionProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether this session hands the routes to the desktop service, and the DNS
  /// restriction of the tunnel service along with them.
  NameBypassSessionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'nameBypassSessionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nameBypassSessionHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return nameBypassSession(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$nameBypassSessionHash() => r'1b3d62b7c61262fd221dadea1a25067edbcd0511';

/// Whether the resolver of this session has a second place to ask, and was
/// asked to use it.

@ProviderFor(namesAskedOnTheNetwork)
final namesAskedOnTheNetworkProvider = NamesAskedOnTheNetworkProvider._();

/// Whether the resolver of this session has a second place to ask, and was
/// asked to use it.

final class NamesAskedOnTheNetworkProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the resolver of this session has a second place to ask, and was
  /// asked to use it.
  NamesAskedOnTheNetworkProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'namesAskedOnTheNetworkProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$namesAskedOnTheNetworkHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return namesAskedOnTheNetwork(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$namesAskedOnTheNetworkHash() =>
    r'409bb1f23508c9a9b0b65524878845c6c33bb612';

/// Whether a rule naming the resolver to ask acts on this session.

@ProviderFor(namesAskedByRule)
final namesAskedByRuleProvider = NamesAskedByRuleProvider._();

/// Whether a rule naming the resolver to ask acts on this session.

final class NamesAskedByRuleProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether a rule naming the resolver to ask acts on this session.
  NamesAskedByRuleProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'namesAskedByRuleProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$namesAskedByRuleHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return namesAskedByRule(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$namesAskedByRuleHash() => r'39066688f3762fe47b3e23e49b3e867909584251';

/// Whether a rule naming the network's own resolver would not act here: the
/// XRay core is never told that resolver, and an older service drops the rule.

@ProviderFor(networkResolverIdle)
final networkResolverIdleProvider = NetworkResolverIdleProvider._();

/// Whether a rule naming the network's own resolver would not act here: the
/// XRay core is never told that resolver, and an older service drops the rule.

final class NetworkResolverIdleProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether a rule naming the network's own resolver would not act here: the
  /// XRay core is never told that resolver, and an older service drops the rule.
  NetworkResolverIdleProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkResolverIdleProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkResolverIdleHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return networkResolverIdle(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$networkResolverIdleHash() =>
    r'a28b1bdcae3297bd9819faaa3681c4fe6aa8bd9a';

/// What the chosen transport does to this connection, and where the queries it
/// carries actually go.

@ProviderFor(dnsTransportEffectState)
final dnsTransportEffectStateProvider = DnsTransportEffectStateProvider._();

/// What the chosen transport does to this connection, and where the queries it
/// carries actually go.

final class DnsTransportEffectStateProvider
    extends
        $FunctionalProvider<
          DnsTransportEffect,
          DnsTransportEffect,
          DnsTransportEffect
        >
    with $Provider<DnsTransportEffect> {
  /// What the chosen transport does to this connection, and where the queries it
  /// carries actually go.
  DnsTransportEffectStateProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dnsTransportEffectStateProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dnsTransportEffectStateHash();

  @$internal
  @override
  $ProviderElement<DnsTransportEffect> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  DnsTransportEffect create(Ref ref) {
    return dnsTransportEffectState(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DnsTransportEffect value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DnsTransportEffect>(value),
    );
  }
}

String _$dnsTransportEffectStateHash() =>
    r'77c031ac4917571fb44890c6195047a4301ad04c';

/// [dnsTransportEffectState] for the live session: what its config names, the
/// policy for the rest. Null where no session config can be read.

@ProviderFor(sessionDnsTransportEffect)
final sessionDnsTransportEffectProvider = SessionDnsTransportEffectProvider._();

/// [dnsTransportEffectState] for the live session: what its config names, the
/// policy for the rest. Null where no session config can be read.

final class SessionDnsTransportEffectProvider
    extends
        $FunctionalProvider<
          DnsTransportEffect?,
          DnsTransportEffect?,
          DnsTransportEffect?
        >
    with $Provider<DnsTransportEffect?> {
  /// [dnsTransportEffectState] for the live session: what its config names, the
  /// policy for the rest. Null where no session config can be read.
  SessionDnsTransportEffectProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionDnsTransportEffectProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionDnsTransportEffectHash();

  @$internal
  @override
  $ProviderElement<DnsTransportEffect?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  DnsTransportEffect? create(Ref ref) {
    return sessionDnsTransportEffect(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DnsTransportEffect? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DnsTransportEffect?>(value),
    );
  }
}

String _$sessionDnsTransportEffectHash() =>
    r'205607d980a702fb908f55a9ea888720e82306d7';

/// The port the app's own fetches fall back to: in proxy mode they go
/// directly, as everything that does not ask for the port does.

@ProviderFor(ownFetchProxy)
final ownFetchProxyProvider = OwnFetchProxyProvider._();

/// The port the app's own fetches fall back to: in proxy mode they go
/// directly, as everything that does not ask for the port does.

final class OwnFetchProxyProvider
    extends $FunctionalProvider<HttpsProxy?, HttpsProxy?, HttpsProxy?>
    with $Provider<HttpsProxy?> {
  /// The port the app's own fetches fall back to: in proxy mode they go
  /// directly, as everything that does not ask for the port does.
  OwnFetchProxyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ownFetchProxyProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ownFetchProxyHash();

  @$internal
  @override
  $ProviderElement<HttpsProxy?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  HttpsProxy? create(Ref ref) {
    return ownFetchProxy(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(HttpsProxy? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<HttpsProxy?>(value),
    );
  }
}

String _$ownFetchProxyHash() => r'897e02e8563185a398b9a7326a71b0235a74af5c';

/// The listener as the live session's config has it, port as bound. Null with
/// no port up or no vouched credentials.

@ProviderFor(liveProxyProfile)
final liveProxyProfileProvider = LiveProxyProfileProvider._();

/// The listener as the live session's config has it, port as bound. Null with
/// no port up or no vouched credentials.

final class LiveProxyProfileProvider
    extends $FunctionalProvider<ProxyProfile?, ProxyProfile?, ProxyProfile?>
    with $Provider<ProxyProfile?> {
  /// The listener as the live session's config has it, port as bound. Null with
  /// no port up or no vouched credentials.
  LiveProxyProfileProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'liveProxyProfileProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$liveProxyProfileHash();

  @$internal
  @override
  $ProviderElement<ProxyProfile?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ProxyProfile? create(Ref ref) {
    return liveProxyProfile(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProxyProfile? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProxyProfile?>(value),
    );
  }
}

String _$liveProxyProfileHash() => r'f8e0ab41c8e9bfec81384dc512bcc0c29fb1d900';

/// The config the live tunnel was raised with, kept whole because a screen
/// shows what went to the engine.

@ProviderFor(RunningTunnelConfig)
final runningTunnelConfigProvider = RunningTunnelConfigProvider._();

/// The config the live tunnel was raised with, kept whole because a screen
/// shows what went to the engine.
final class RunningTunnelConfigProvider
    extends $NotifierProvider<RunningTunnelConfig, Map<String, Object?>?> {
  /// The config the live tunnel was raised with, kept whole because a screen
  /// shows what went to the engine.
  RunningTunnelConfigProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'runningTunnelConfigProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$runningTunnelConfigHash();

  @$internal
  @override
  RunningTunnelConfig create() => RunningTunnelConfig();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, Object?>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, Object?>?>(value),
    );
  }
}

String _$runningTunnelConfigHash() =>
    r'6c998ce2c3c8a3f3b304ef7443024b7477ef99b2';

/// The config the live tunnel was raised with, kept whole because a screen
/// shows what went to the engine.

abstract class _$RunningTunnelConfig extends $Notifier<Map<String, Object?>?> {
  Map<String, Object?>? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Map<String, Object?>?, Map<String, Object?>?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<String, Object?>?, Map<String, Object?>?>,
              Map<String, Object?>?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether the settings have moved away from what the live tunnel carries.
/// The platform's word comes first: the tunnel may have been raised by the
/// console, by the service after its restart, or before this window opened.

@ProviderFor(tunnelConfigDrift)
final tunnelConfigDriftProvider = TunnelConfigDriftProvider._();

/// Whether the settings have moved away from what the live tunnel carries.
/// The platform's word comes first: the tunnel may have been raised by the
/// console, by the service after its restart, or before this window opened.

final class TunnelConfigDriftProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the settings have moved away from what the live tunnel carries.
  /// The platform's word comes first: the tunnel may have been raised by the
  /// console, by the service after its restart, or before this window opened.
  TunnelConfigDriftProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelConfigDriftProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelConfigDriftHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return tunnelConfigDrift(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$tunnelConfigDriftHash() => r'3df12c97bb5ffe620992fe7b7974607905be9273';

@ProviderFor(knockRunner)
final knockRunnerProvider = KnockRunnerProvider._();

final class KnockRunnerProvider
    extends $FunctionalProvider<KnockRunner, KnockRunner, KnockRunner>
    with $Provider<KnockRunner> {
  KnockRunnerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'knockRunnerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$knockRunnerHash();

  @$internal
  @override
  $ProviderElement<KnockRunner> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  KnockRunner create(Ref ref) {
    return knockRunner(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(KnockRunner value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<KnockRunner>(value),
    );
  }
}

String _$knockRunnerHash() => r'f265a20914f56814b6ee4f94e8afd0421bbb7eb4';

@ProviderFor(endpointChooser)
final endpointChooserProvider = EndpointChooserProvider._();

final class EndpointChooserProvider
    extends
        $FunctionalProvider<EndpointChooser, EndpointChooser, EndpointChooser>
    with $Provider<EndpointChooser> {
  EndpointChooserProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'endpointChooserProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$endpointChooserHash();

  @$internal
  @override
  $ProviderElement<EndpointChooser> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  EndpointChooser create(Ref ref) {
    return endpointChooser(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(EndpointChooser value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<EndpointChooser>(value),
    );
  }
}

String _$endpointChooserHash() => r'b8fc6a402f9cee165f1ec7d7a4a3283c7f5c60dc';

@ProviderFor(ConnectionStateController)
final connectionStateControllerProvider = ConnectionStateControllerProvider._();

final class ConnectionStateControllerProvider
    extends $NotifierProvider<ConnectionStateController, ConnectionStatus> {
  ConnectionStateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectionStateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectionStateControllerHash();

  @$internal
  @override
  ConnectionStateController create() => ConnectionStateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ConnectionStatus value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ConnectionStatus>(value),
    );
  }
}

String _$connectionStateControllerHash() =>
    r'0389f17284129bd019e384b9cd70f158f8dc44f8';

abstract class _$ConnectionStateController extends $Notifier<ConnectionStatus> {
  ConnectionStatus build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ConnectionStatus, ConnectionStatus>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ConnectionStatus, ConnectionStatus>,
              ConnectionStatus,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether the tunnel that is up is the one this server raised.

@ProviderFor(sessionRunsOn)
final sessionRunsOnProvider = SessionRunsOnFamily._();

/// Whether the tunnel that is up is the one this server raised.

final class SessionRunsOnProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether the tunnel that is up is the one this server raised.
  SessionRunsOnProvider._({
    required SessionRunsOnFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'sessionRunsOnProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$sessionRunsOnHash();

  @override
  String toString() {
    return r'sessionRunsOnProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    final argument = this.argument as String;
    return sessionRunsOn(ref, argument);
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
    return other is SessionRunsOnProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$sessionRunsOnHash() => r'5b1f02e54fb2f1243cd55e95408203e91aad0aca';

/// Whether the tunnel that is up is the one this server raised.

final class SessionRunsOnFamily extends $Family
    with $FunctionalFamilyOverride<bool, String> {
  SessionRunsOnFamily._()
    : super(
        retry: null,
        name: r'sessionRunsOnProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Whether the tunnel that is up is the one this server raised.

  SessionRunsOnProvider call(String serverId) =>
      SessionRunsOnProvider._(argument: serverId, from: this);

  @override
  String toString() => r'sessionRunsOnProvider';
}

/// Whether names are kept inside the tunnel. Its own leaf: it answers seconds
/// after connected and changes without the connection changing.

@ProviderFor(DnsGuardController)
final dnsGuardControllerProvider = DnsGuardControllerProvider._();

/// Whether names are kept inside the tunnel. Its own leaf: it answers seconds
/// after connected and changes without the connection changing.
final class DnsGuardControllerProvider
    extends $NotifierProvider<DnsGuardController, DnsGuard> {
  /// Whether names are kept inside the tunnel. Its own leaf: it answers seconds
  /// after connected and changes without the connection changing.
  DnsGuardControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dnsGuardControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dnsGuardControllerHash();

  @$internal
  @override
  DnsGuardController create() => DnsGuardController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DnsGuard value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DnsGuard>(value),
    );
  }
}

String _$dnsGuardControllerHash() =>
    r'45f6e792310e50e2806323bbf93a787dbdbafe49';

/// Whether names are kept inside the tunnel. Its own leaf: it answers seconds
/// after connected and changes without the connection changing.

abstract class _$DnsGuardController extends $Notifier<DnsGuard> {
  DnsGuard build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DnsGuard, DnsGuard>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DnsGuard, DnsGuard>,
              DnsGuard,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The port the session is heard on, off the session rather than the profile:
/// the sharing mode asks for every interface.

@ProviderFor(ProxySessionController)
final proxySessionControllerProvider = ProxySessionControllerProvider._();

/// The port the session is heard on, off the session rather than the profile:
/// the sharing mode asks for every interface.
final class ProxySessionControllerProvider
    extends $NotifierProvider<ProxySessionController, ProxySession> {
  /// The port the session is heard on, off the session rather than the profile:
  /// the sharing mode asks for every interface.
  ProxySessionControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'proxySessionControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$proxySessionControllerHash();

  @$internal
  @override
  ProxySessionController create() => ProxySessionController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ProxySession value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ProxySession>(value),
    );
  }
}

String _$proxySessionControllerHash() =>
    r'502ae870bcf705f8e8dcdfbfba4ad8dba36252db';

/// The port the session is heard on, off the session rather than the profile:
/// the sharing mode asks for every interface.

abstract class _$ProxySessionController extends $Notifier<ProxySession> {
  ProxySession build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ProxySession, ProxySession>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ProxySession, ProxySession>,
              ProxySession,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The network a neighbour is pointed at, chosen before the start or during the
/// session. Not stored past it, since another start may stand on other networks.

@ProviderFor(ProxyShareChoice)
final proxyShareChoiceProvider = ProxyShareChoiceProvider._();

/// The network a neighbour is pointed at, chosen before the start or during the
/// session. Not stored past it, since another start may stand on other networks.
final class ProxyShareChoiceProvider
    extends $NotifierProvider<ProxyShareChoice, String?> {
  /// The network a neighbour is pointed at, chosen before the start or during the
  /// session. Not stored past it, since another start may stand on other networks.
  ProxyShareChoiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'proxyShareChoiceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$proxyShareChoiceHash();

  @$internal
  @override
  ProxyShareChoice create() => ProxyShareChoice();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$proxyShareChoiceHash() => r'ca74bf10c899c7ee933153fcc0281d138cb835be';

/// The network a neighbour is pointed at, chosen before the start or during the
/// session. Not stored past it, since another start may stand on other networks.

abstract class _$ProxyShareChoice extends $Notifier<String?> {
  String? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String?, String?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String?, String?>,
              String?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The running port's address as the screens name it.

@ProviderFor(proxyAddress)
final proxyAddressProvider = ProxyAddressProvider._();

/// The running port's address as the screens name it.

final class ProxyAddressProvider
    extends $FunctionalProvider<String, String, String>
    with $Provider<String> {
  /// The running port's address as the screens name it.
  ProxyAddressProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'proxyAddressProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$proxyAddressHash();

  @$internal
  @override
  $ProviderElement<String> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String create(Ref ref) {
    return proxyAddress(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$proxyAddressHash() => r'4e01a9af625c54527884a1f1962d2add1153e2c4';

/// Whether a rule about a name acts for the session that is up.

@ProviderFor(NameRoutingStateController)
final nameRoutingStateControllerProvider =
    NameRoutingStateControllerProvider._();

/// Whether a rule about a name acts for the session that is up.
final class NameRoutingStateControllerProvider
    extends $NotifierProvider<NameRoutingStateController, NameRoutingState> {
  /// Whether a rule about a name acts for the session that is up.
  NameRoutingStateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'nameRoutingStateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nameRoutingStateControllerHash();

  @$internal
  @override
  NameRoutingStateController create() => NameRoutingStateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NameRoutingState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NameRoutingState>(value),
    );
  }
}

String _$nameRoutingStateControllerHash() =>
    r'd616f7cc48abe7f7ce8c2c4ef5b0c82820b38669';

/// Whether a rule about a name acts for the session that is up.

abstract class _$NameRoutingStateController
    extends $Notifier<NameRoutingState> {
  NameRoutingState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<NameRoutingState, NameRoutingState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<NameRoutingState, NameRoutingState>,
              NameRoutingState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The session's resolver, which can change with the network under a live tunnel.

@ProviderFor(ResolverStateController)
final resolverStateControllerProvider = ResolverStateControllerProvider._();

/// The session's resolver, which can change with the network under a live tunnel.
final class ResolverStateControllerProvider
    extends $NotifierProvider<ResolverStateController, ResolverState> {
  /// The session's resolver, which can change with the network under a live tunnel.
  ResolverStateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resolverStateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resolverStateControllerHash();

  @$internal
  @override
  ResolverStateController create() => ResolverStateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ResolverState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ResolverState>(value),
    );
  }
}

String _$resolverStateControllerHash() =>
    r'e4ab8ec31c1afed6adde7e94dad6c264b96db1db';

/// The session's resolver, which can change with the network under a live tunnel.

abstract class _$ResolverStateController extends $Notifier<ResolverState> {
  ResolverState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ResolverState, ResolverState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ResolverState, ResolverState>,
              ResolverState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What the kill switch has in place, as opposed to the mode. Not cleared on a
/// failure: strict mode blocking with nothing up is its whole point.

@ProviderFor(KillSwitchStateController)
final killSwitchStateControllerProvider = KillSwitchStateControllerProvider._();

/// What the kill switch has in place, as opposed to the mode. Not cleared on a
/// failure: strict mode blocking with nothing up is its whole point.
final class KillSwitchStateControllerProvider
    extends $NotifierProvider<KillSwitchStateController, KillSwitchState> {
  /// What the kill switch has in place, as opposed to the mode. Not cleared on a
  /// failure: strict mode blocking with nothing up is its whole point.
  KillSwitchStateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'killSwitchStateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$killSwitchStateControllerHash();

  @$internal
  @override
  KillSwitchStateController create() => KillSwitchStateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(KillSwitchState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<KillSwitchState>(value),
    );
  }
}

String _$killSwitchStateControllerHash() =>
    r'edea21b5ba35477543a1aab1fcc5854fb2940b80';

/// What the kill switch has in place, as opposed to the mode. Not cleared on a
/// failure: strict mode blocking with nothing up is its whole point.

abstract class _$KillSwitchStateController extends $Notifier<KillSwitchState> {
  KillSwitchState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<KillSwitchState, KillSwitchState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<KillSwitchState, KillSwitchState>,
              KillSwitchState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// As the platform last said. Not cleared on a failure, which says nothing
/// about the network.

@ProviderFor(NetworkReachabilityController)
final networkReachabilityControllerProvider =
    NetworkReachabilityControllerProvider._();

/// As the platform last said. Not cleared on a failure, which says nothing
/// about the network.
final class NetworkReachabilityControllerProvider
    extends
        $NotifierProvider<NetworkReachabilityController, NetworkReachability> {
  /// As the platform last said. Not cleared on a failure, which says nothing
  /// about the network.
  NetworkReachabilityControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkReachabilityControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkReachabilityControllerHash();

  @$internal
  @override
  NetworkReachabilityController create() => NetworkReachabilityController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NetworkReachability value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NetworkReachability>(value),
    );
  }
}

String _$networkReachabilityControllerHash() =>
    r'16a786966685522907600f01cb2a756089b92af2';

/// As the platform last said. Not cleared on a failure, which says nothing
/// about the network.

abstract class _$NetworkReachabilityController
    extends $Notifier<NetworkReachability> {
  NetworkReachability build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<NetworkReachability, NetworkReachability>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<NetworkReachability, NetworkReachability>,
              NetworkReachability,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Tunnels whose routes outrank the session's. Kept through a failure, where
/// the name matters most.

@ProviderFor(ForeignTunnelsController)
final foreignTunnelsControllerProvider = ForeignTunnelsControllerProvider._();

/// Tunnels whose routes outrank the session's. Kept through a failure, where
/// the name matters most.
final class ForeignTunnelsControllerProvider
    extends $NotifierProvider<ForeignTunnelsController, List<ForeignTunnel>> {
  /// Tunnels whose routes outrank the session's. Kept through a failure, where
  /// the name matters most.
  ForeignTunnelsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'foreignTunnelsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$foreignTunnelsControllerHash();

  @$internal
  @override
  ForeignTunnelsController create() => ForeignTunnelsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<ForeignTunnel> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<ForeignTunnel>>(value),
    );
  }
}

String _$foreignTunnelsControllerHash() =>
    r'9265c14458e10a871c2d653753c34e020adeaacc';

/// Tunnels whose routes outrank the session's. Kept through a failure, where
/// the name matters most.

abstract class _$ForeignTunnelsController
    extends $Notifier<List<ForeignTunnel>> {
  List<ForeignTunnel> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<ForeignTunnel>, List<ForeignTunnel>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<ForeignTunnel>, List<ForeignTunnel>>,
              List<ForeignTunnel>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// As the platform last reported it, null where it reports none.

@ProviderFor(RunningConfigDigestController)
final runningConfigDigestControllerProvider =
    RunningConfigDigestControllerProvider._();

/// As the platform last reported it, null where it reports none.
final class RunningConfigDigestControllerProvider
    extends $NotifierProvider<RunningConfigDigestController, String?> {
  /// As the platform last reported it, null where it reports none.
  RunningConfigDigestControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'runningConfigDigestControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$runningConfigDigestControllerHash();

  @$internal
  @override
  RunningConfigDigestController create() => RunningConfigDigestController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$runningConfigDigestControllerHash() =>
    r'4c864602ed291eb813cd6f41903c2efeaaaddab5';

/// As the platform last reported it, null where it reports none.

abstract class _$RunningConfigDigestController extends $Notifier<String?> {
  String? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String?, String?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String?, String?>,
              String?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The server address the service last named for the session, null where it
/// names none.

@ProviderFor(SessionEntryController)
final sessionEntryControllerProvider = SessionEntryControllerProvider._();

/// The server address the service last named for the session, null where it
/// names none.
final class SessionEntryControllerProvider
    extends $NotifierProvider<SessionEntryController, InternetAddress?> {
  /// The server address the service last named for the session, null where it
  /// names none.
  SessionEntryControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionEntryControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionEntryControllerHash();

  @$internal
  @override
  SessionEntryController create() => SessionEntryController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InternetAddress? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InternetAddress?>(value),
    );
  }
}

String _$sessionEntryControllerHash() =>
    r'f9b29e705fe271d68550215408451b95ac22784a';

/// The server address the service last named for the session, null where it
/// names none.

abstract class _$SessionEntryController extends $Notifier<InternetAddress?> {
  InternetAddress? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<InternetAddress?, InternetAddress?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<InternetAddress?, InternetAddress?>,
              InternetAddress?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// As the service last named it, null where it names none.

@ProviderFor(RunningSessionController)
final runningSessionControllerProvider = RunningSessionControllerProvider._();

/// As the service last named it, null where it names none.
final class RunningSessionControllerProvider
    extends $NotifierProvider<RunningSessionController, RunningSession?> {
  /// As the service last named it, null where it names none.
  RunningSessionControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'runningSessionControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$runningSessionControllerHash();

  @$internal
  @override
  RunningSessionController create() => RunningSessionController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RunningSession? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RunningSession?>(value),
    );
  }
}

String _$runningSessionControllerHash() =>
    r'df835c14a2103901f2d78f3d94f84e53792bc8dd';

/// As the service last named it, null where it names none.

abstract class _$RunningSessionController extends $Notifier<RunningSession?> {
  RunningSession? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<RunningSession?, RunningSession?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<RunningSession?, RunningSession?>,
              RunningSession?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The running session when the choice could not follow it: a server this
/// window does not hold, or a config raised past every window.

@ProviderFor(foreignSession)
final foreignSessionProvider = ForeignSessionProvider._();

/// The running session when the choice could not follow it: a server this
/// window does not hold, or a config raised past every window.

final class ForeignSessionProvider
    extends
        $FunctionalProvider<RunningSession?, RunningSession?, RunningSession?>
    with $Provider<RunningSession?> {
  /// The running session when the choice could not follow it: a server this
  /// window does not hold, or a config raised past every window.
  ForeignSessionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'foreignSessionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$foreignSessionHash();

  @$internal
  @override
  $ProviderElement<RunningSession?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  RunningSession? create(Ref ref) {
    return foreignSession(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RunningSession? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RunningSession?>(value),
    );
  }
}

String _$foreignSessionHash() => r'b8fd92d0dff5f75b8ec7710cab049caed19d0e78';

/// Whether this window is moving the session onto the server just chosen: the
/// service names the new server only once it took it, and until then the old
/// session is the one being left, not a foreign one.

@ProviderFor(SessionMovingController)
final sessionMovingControllerProvider = SessionMovingControllerProvider._();

/// Whether this window is moving the session onto the server just chosen: the
/// service names the new server only once it took it, and until then the old
/// session is the one being left, not a foreign one.
final class SessionMovingControllerProvider
    extends $NotifierProvider<SessionMovingController, bool> {
  /// Whether this window is moving the session onto the server just chosen: the
  /// service names the new server only once it took it, and until then the old
  /// session is the one being left, not a foreign one.
  SessionMovingControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionMovingControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionMovingControllerHash();

  @$internal
  @override
  SessionMovingController create() => SessionMovingController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sessionMovingControllerHash() =>
    r'd7c2c4ad5ad54f13205d0b0e4cca6bb083d472e7';

/// Whether this window is moving the session onto the server just chosen: the
/// service names the new server only once it took it, and until then the old
/// session is the one being left, not a foreign one.

abstract class _$SessionMovingController extends $Notifier<bool> {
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

/// Whether the tunnel is down because somebody stopped or paused it, here or
/// from another client, rather than by a failure.

@ProviderFor(StopAskedController)
final stopAskedControllerProvider = StopAskedControllerProvider._();

/// Whether the tunnel is down because somebody stopped or paused it, here or
/// from another client, rather than by a failure.
final class StopAskedControllerProvider
    extends $NotifierProvider<StopAskedController, bool> {
  /// Whether the tunnel is down because somebody stopped or paused it, here or
  /// from another client, rather than by a failure.
  StopAskedControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'stopAskedControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$stopAskedControllerHash();

  @$internal
  @override
  StopAskedController create() => StopAskedController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$stopAskedControllerHash() =>
    r'696dc10267ca2f54748867087557f5d396ed221c';

/// Whether the tunnel is down because somebody stopped or paused it, here or
/// from another client, rather than by a failure.

abstract class _$StopAskedController extends $Notifier<bool> {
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

/// Whether the server of the live XRay session answers only in scraps.

@ProviderFor(StarvedSessionController)
final starvedSessionControllerProvider = StarvedSessionControllerProvider._();

/// Whether the server of the live XRay session answers only in scraps.
final class StarvedSessionControllerProvider
    extends $NotifierProvider<StarvedSessionController, bool> {
  /// Whether the server of the live XRay session answers only in scraps.
  StarvedSessionControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'starvedSessionControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$starvedSessionControllerHash();

  @$internal
  @override
  StarvedSessionController create() => StarvedSessionController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$starvedSessionControllerHash() =>
    r'c1191f69e119445e84b4804a12b7e9bca4355198';

/// Whether the server of the live XRay session answers only in scraps.

abstract class _$StarvedSessionController extends $Notifier<bool> {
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

/// Whether the desktop session is still laying its routes and resolver.

@ProviderFor(SessionSettlingController)
final sessionSettlingControllerProvider = SessionSettlingControllerProvider._();

/// Whether the desktop session is still laying its routes and resolver.
final class SessionSettlingControllerProvider
    extends $NotifierProvider<SessionSettlingController, bool> {
  /// Whether the desktop session is still laying its routes and resolver.
  SessionSettlingControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionSettlingControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionSettlingControllerHash();

  @$internal
  @override
  SessionSettlingController create() => SessionSettlingController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sessionSettlingControllerHash() =>
    r'2a9ee42bd08adb21eefd692f6a3a37086f68e1ca';

/// Whether the desktop session is still laying its routes and resolver.

abstract class _$SessionSettlingController extends $Notifier<bool> {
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

/// Connected with its routes and resolver in: what the session's checks wait
/// for, since a desktop session reads connected before it carries anything.

@ProviderFor(sessionSettled)
final sessionSettledProvider = SessionSettledProvider._();

/// Connected with its routes and resolver in: what the session's checks wait
/// for, since a desktop session reads connected before it carries anything.

final class SessionSettledProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Connected with its routes and resolver in: what the session's checks wait
  /// for, since a desktop session reads connected before it carries anything.
  SessionSettledProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionSettledProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionSettledHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return sessionSettled(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sessionSettledHash() => r'7f913c7961e98a8e3edbd153fd30cffdf9344ae9';

/// Beside [KillSwitchStateController], which every other reader switches on.

@ProviderFor(KillSwitchShortfallController)
final killSwitchShortfallControllerProvider =
    KillSwitchShortfallControllerProvider._();

/// Beside [KillSwitchStateController], which every other reader switches on.
final class KillSwitchShortfallControllerProvider
    extends
        $NotifierProvider<KillSwitchShortfallController, KillSwitchShortfall> {
  /// Beside [KillSwitchStateController], which every other reader switches on.
  KillSwitchShortfallControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'killSwitchShortfallControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$killSwitchShortfallControllerHash();

  @$internal
  @override
  KillSwitchShortfallController create() => KillSwitchShortfallController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(KillSwitchShortfall value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<KillSwitchShortfall>(value),
    );
  }
}

String _$killSwitchShortfallControllerHash() =>
    r'213ce55b685c8b4467825af726bd563f11bfa49c';

/// Beside [KillSwitchStateController], which every other reader switches on.

abstract class _$KillSwitchShortfallController
    extends $Notifier<KillSwitchShortfall> {
  KillSwitchShortfall build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<KillSwitchShortfall, KillSwitchShortfall>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<KillSwitchShortfall, KillSwitchShortfall>,
              KillSwitchShortfall,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// [TunnelStatus.killSwitchPrograms], beside [KillSwitchStateController].

@ProviderFor(KillSwitchProgramsController)
final killSwitchProgramsControllerProvider =
    KillSwitchProgramsControllerProvider._();

/// [TunnelStatus.killSwitchPrograms], beside [KillSwitchStateController].
final class KillSwitchProgramsControllerProvider
    extends $NotifierProvider<KillSwitchProgramsController, int> {
  /// [TunnelStatus.killSwitchPrograms], beside [KillSwitchStateController].
  KillSwitchProgramsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'killSwitchProgramsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$killSwitchProgramsControllerHash();

  @$internal
  @override
  KillSwitchProgramsController create() => KillSwitchProgramsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$killSwitchProgramsControllerHash() =>
    r'75197915660b194c511afc306a5b35d8694e45a2';

/// [TunnelStatus.killSwitchPrograms], beside [KillSwitchStateController].

abstract class _$KillSwitchProgramsController extends $Notifier<int> {
  int build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int, int>,
              int,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(InvisibilityStateController)
final invisibilityStateControllerProvider =
    InvisibilityStateControllerProvider._();

final class InvisibilityStateControllerProvider
    extends $NotifierProvider<InvisibilityStateController, InvisibilityState> {
  InvisibilityStateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'invisibilityStateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$invisibilityStateControllerHash();

  @$internal
  @override
  InvisibilityStateController create() => InvisibilityStateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InvisibilityState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InvisibilityState>(value),
    );
  }
}

String _$invisibilityStateControllerHash() =>
    r'6e7cf0181f6cc58f28c2c8cb843690fc9c0684cd';

abstract class _$InvisibilityStateController
    extends $Notifier<InvisibilityState> {
  InvisibilityState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<InvisibilityState, InvisibilityState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<InvisibilityState, InvisibilityState>,
              InvisibilityState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What the desktop service has in place for the blocked apps.

@ProviderFor(AppBlockStateController)
final appBlockStateControllerProvider = AppBlockStateControllerProvider._();

/// What the desktop service has in place for the blocked apps.
final class AppBlockStateControllerProvider
    extends $NotifierProvider<AppBlockStateController, AppBlockState> {
  /// What the desktop service has in place for the blocked apps.
  AppBlockStateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appBlockStateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appBlockStateControllerHash();

  @$internal
  @override
  AppBlockStateController create() => AppBlockStateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppBlockState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppBlockState>(value),
    );
  }
}

String _$appBlockStateControllerHash() =>
    r'4ff94174b50393284d6b9543acdd4e7041d5f4f6';

/// What the desktop service has in place for the blocked apps.

abstract class _$AppBlockStateController extends $Notifier<AppBlockState> {
  AppBlockState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppBlockState, AppBlockState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppBlockState, AppBlockState>,
              AppBlockState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Beside [AppBlockStateController]: the programs an active desktop block left
/// out.

@ProviderFor(AppBlockShortfallController)
final appBlockShortfallControllerProvider =
    AppBlockShortfallControllerProvider._();

/// Beside [AppBlockStateController]: the programs an active desktop block left
/// out.
final class AppBlockShortfallControllerProvider
    extends $NotifierProvider<AppBlockShortfallController, AppBlockShortfall?> {
  /// Beside [AppBlockStateController]: the programs an active desktop block left
  /// out.
  AppBlockShortfallControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appBlockShortfallControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appBlockShortfallControllerHash();

  @$internal
  @override
  AppBlockShortfallController create() => AppBlockShortfallController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppBlockShortfall? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppBlockShortfall?>(value),
    );
  }
}

String _$appBlockShortfallControllerHash() =>
    r'9f3fd0f16848c4571210f3c2c56977cf683d9f58';

/// Beside [AppBlockStateController]: the programs an active desktop block left
/// out.

abstract class _$AppBlockShortfallController
    extends $Notifier<AppBlockShortfall?> {
  AppBlockShortfall? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppBlockShortfall?, AppBlockShortfall?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppBlockShortfall?, AppBlockShortfall?>,
              AppBlockShortfall?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What the session does with the blocked apps, wherever it is said. An equal
/// answer on the next sample notifies no one.

@ProviderFor(sessionAppBlock)
final sessionAppBlockProvider = SessionAppBlockProvider._();

/// What the session does with the blocked apps, wherever it is said. An equal
/// answer on the next sample notifies no one.

final class SessionAppBlockProvider
    extends $FunctionalProvider<AppBlockState, AppBlockState, AppBlockState>
    with $Provider<AppBlockState> {
  /// What the session does with the blocked apps, wherever it is said. An equal
  /// answer on the next sample notifies no one.
  SessionAppBlockProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionAppBlockProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionAppBlockHash();

  @$internal
  @override
  $ProviderElement<AppBlockState> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AppBlockState create(Ref ref) {
    return sessionAppBlock(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppBlockState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppBlockState>(value),
    );
  }
}

String _$sessionAppBlockHash() => r'06553d47d088877c7c4c3d2d15321f453d3d3bb0';

/// Whether the kill switch is off until the next connection. Kept through a
/// failure.

@ProviderFor(KillSwitchLiftedController)
final killSwitchLiftedControllerProvider =
    KillSwitchLiftedControllerProvider._();

/// Whether the kill switch is off until the next connection. Kept through a
/// failure.
final class KillSwitchLiftedControllerProvider
    extends $NotifierProvider<KillSwitchLiftedController, bool> {
  /// Whether the kill switch is off until the next connection. Kept through a
  /// failure.
  KillSwitchLiftedControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'killSwitchLiftedControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$killSwitchLiftedControllerHash();

  @$internal
  @override
  KillSwitchLiftedController create() => KillSwitchLiftedController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$killSwitchLiftedControllerHash() =>
    r'93335e4ba13e3e5291b9ef4d1a9c1a54d6e90ac7';

/// Whether the kill switch is off until the next connection. Kept through a
/// failure.

abstract class _$KillSwitchLiftedController extends $Notifier<bool> {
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

/// Whether the soft kill switch closed the network after a session that broke.
/// Kept through a failure.

@ProviderFor(NetworkHeldController)
final networkHeldControllerProvider = NetworkHeldControllerProvider._();

/// Whether the soft kill switch closed the network after a session that broke.
/// Kept through a failure.
final class NetworkHeldControllerProvider
    extends $NotifierProvider<NetworkHeldController, bool> {
  /// Whether the soft kill switch closed the network after a session that broke.
  /// Kept through a failure.
  NetworkHeldControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'networkHeldControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$networkHeldControllerHash();

  @$internal
  @override
  NetworkHeldController create() => NetworkHeldController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$networkHeldControllerHash() =>
    r'd035d2012953a3e331b40c4e6979d8f6348430bc';

/// Whether the soft kill switch closed the network after a session that broke.
/// Kept through a failure.

abstract class _$NetworkHeldController extends $Notifier<bool> {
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

/// When a trial of the strict kill switch ends by itself, null while none
/// runs. Kept through a failure.

@ProviderFor(KillSwitchTrialEndController)
final killSwitchTrialEndControllerProvider =
    KillSwitchTrialEndControllerProvider._();

/// When a trial of the strict kill switch ends by itself, null while none
/// runs. Kept through a failure.
final class KillSwitchTrialEndControllerProvider
    extends $NotifierProvider<KillSwitchTrialEndController, PauseEnd?> {
  /// When a trial of the strict kill switch ends by itself, null while none
  /// runs. Kept through a failure.
  KillSwitchTrialEndControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'killSwitchTrialEndControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$killSwitchTrialEndControllerHash();

  @$internal
  @override
  KillSwitchTrialEndController create() => KillSwitchTrialEndController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PauseEnd? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PauseEnd?>(value),
    );
  }
}

String _$killSwitchTrialEndControllerHash() =>
    r'de111fb971b31fef0eb079f5b93d160681ee5a66';

/// When a trial of the strict kill switch ends by itself, null while none
/// runs. Kept through a failure.

abstract class _$KillSwitchTrialEndController extends $Notifier<PauseEnd?> {
  PauseEnd? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PauseEnd?, PauseEnd?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PauseEnd?, PauseEnd?>,
              PauseEnd?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether the desktop service holds a setting it could not write down. Kept
/// through a failure.

@ProviderFor(UnsavedSettingsController)
final unsavedSettingsControllerProvider = UnsavedSettingsControllerProvider._();

/// Whether the desktop service holds a setting it could not write down. Kept
/// through a failure.
final class UnsavedSettingsControllerProvider
    extends $NotifierProvider<UnsavedSettingsController, bool> {
  /// Whether the desktop service holds a setting it could not write down. Kept
  /// through a failure.
  UnsavedSettingsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'unsavedSettingsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$unsavedSettingsControllerHash();

  @$internal
  @override
  UnsavedSettingsController create() => UnsavedSettingsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$unsavedSettingsControllerHash() =>
    r'c682a124563faa697251934becc9ba4e93fd52b0';

/// Whether the desktop service holds a setting it could not write down. Kept
/// through a failure.

abstract class _$UnsavedSettingsController extends $Notifier<bool> {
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

/// When a down tunnel comes back by itself, or null. Not a [ConnectionStatus]:
/// a pause is exactly «disconnected» to everything that acts on the tunnel.

@ProviderFor(PausedUntilController)
final pausedUntilControllerProvider = PausedUntilControllerProvider._();

/// When a down tunnel comes back by itself, or null. Not a [ConnectionStatus]:
/// a pause is exactly «disconnected» to everything that acts on the tunnel.
final class PausedUntilControllerProvider
    extends $NotifierProvider<PausedUntilController, PauseEnd?> {
  /// When a down tunnel comes back by itself, or null. Not a [ConnectionStatus]:
  /// a pause is exactly «disconnected» to everything that acts on the tunnel.
  PausedUntilControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pausedUntilControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pausedUntilControllerHash();

  @$internal
  @override
  PausedUntilController create() => PausedUntilController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PauseEnd? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PauseEnd?>(value),
    );
  }
}

String _$pausedUntilControllerHash() =>
    r'58e82bf1243197e4ee0cdd127e3b9533fd1fb5d8';

/// When a down tunnel comes back by itself, or null. Not a [ConnectionStatus]:
/// a pause is exactly «disconnected» to everything that acts on the tunnel.

abstract class _$PausedUntilController extends $Notifier<PauseEnd?> {
  PauseEnd? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PauseEnd?, PauseEnd?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PauseEnd?, PauseEnd?>,
              PauseEnd?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Ticks only for the leaf that draws it and only while the screen is shown.
/// A suspended device stops the monotonic clock, so showing the screen asks
/// the platform for what is left.

@ProviderFor(PauseCountdownController)
final pauseCountdownControllerProvider = PauseCountdownControllerProvider._();

/// Ticks only for the leaf that draws it and only while the screen is shown.
/// A suspended device stops the monotonic clock, so showing the screen asks
/// the platform for what is left.
final class PauseCountdownControllerProvider
    extends $NotifierProvider<PauseCountdownController, Duration> {
  /// Ticks only for the leaf that draws it and only while the screen is shown.
  /// A suspended device stops the monotonic clock, so showing the screen asks
  /// the platform for what is left.
  PauseCountdownControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pauseCountdownControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pauseCountdownControllerHash();

  @$internal
  @override
  PauseCountdownController create() => PauseCountdownController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration>(value),
    );
  }
}

String _$pauseCountdownControllerHash() =>
    r'3ec664b1cbbcf2766d6e782c8141e74483cf8f70';

/// Ticks only for the leaf that draws it and only while the screen is shown.
/// A suspended device stops the monotonic clock, so showing the screen asks
/// the platform for what is left.

abstract class _$PauseCountdownController extends $Notifier<Duration> {
  Duration build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Duration, Duration>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Duration, Duration>,
              Duration,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether the system holds this app as its always-on VPN, which a pause cannot
/// survive, and blocks connections without it. Only a running service can
/// tell, so it rides the tunnel status.

@ProviderFor(SystemAlwaysOnController)
final systemAlwaysOnControllerProvider = SystemAlwaysOnControllerProvider._();

/// Whether the system holds this app as its always-on VPN, which a pause cannot
/// survive, and blocks connections without it. Only a running service can
/// tell, so it rides the tunnel status.
final class SystemAlwaysOnControllerProvider
    extends $NotifierProvider<SystemAlwaysOnController, SystemAlwaysOn> {
  /// Whether the system holds this app as its always-on VPN, which a pause cannot
  /// survive, and blocks connections without it. Only a running service can
  /// tell, so it rides the tunnel status.
  SystemAlwaysOnControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'systemAlwaysOnControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$systemAlwaysOnControllerHash();

  @$internal
  @override
  SystemAlwaysOnController create() => SystemAlwaysOnController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SystemAlwaysOn value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SystemAlwaysOn>(value),
    );
  }
}

String _$systemAlwaysOnControllerHash() =>
    r'972c7b1449f0e266f954c9ff55698a685ac1d2ad';

/// Whether the system holds this app as its always-on VPN, which a pause cannot
/// survive, and blocks connections without it. Only a running service can
/// tell, so it rides the tunnel status.

abstract class _$SystemAlwaysOnController extends $Notifier<SystemAlwaysOn> {
  SystemAlwaysOn build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SystemAlwaysOn, SystemAlwaysOn>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SystemAlwaysOn, SystemAlwaysOn>,
              SystemAlwaysOn,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether a rule about the network is what holds the tunnel down.

@ProviderFor(TrustedNetworkHoldController)
final trustedNetworkHoldControllerProvider =
    TrustedNetworkHoldControllerProvider._();

/// Whether a rule about the network is what holds the tunnel down.
final class TrustedNetworkHoldControllerProvider
    extends $NotifierProvider<TrustedNetworkHoldController, bool> {
  /// Whether a rule about the network is what holds the tunnel down.
  TrustedNetworkHoldControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'trustedNetworkHoldControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$trustedNetworkHoldControllerHash();

  @$internal
  @override
  TrustedNetworkHoldController create() => TrustedNetworkHoldController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$trustedNetworkHoldControllerHash() =>
    r'c8531b8011965f15bee810d419af5699163a514b';

/// Whether a rule about the network is what holds the tunnel down.

abstract class _$TrustedNetworkHoldController extends $Notifier<bool> {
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

/// Set while the service holds the tunnel down for the sign-in page of a network.

@ProviderFor(PortalHoldController)
final portalHoldControllerProvider = PortalHoldControllerProvider._();

/// Set while the service holds the tunnel down for the sign-in page of a network.
final class PortalHoldControllerProvider
    extends $NotifierProvider<PortalHoldController, bool> {
  /// Set while the service holds the tunnel down for the sign-in page of a network.
  PortalHoldControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'portalHoldControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$portalHoldControllerHash();

  @$internal
  @override
  PortalHoldController create() => PortalHoldController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$portalHoldControllerHash() =>
    r'e1d3340fefa5b8dcb03ad57d51d8b65787f56a50';

/// Set while the service holds the tunnel down for the sign-in page of a network.

abstract class _$PortalHoldController extends $Notifier<bool> {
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

/// Set while the obfuscation autotune owns the tunnel, so its candidates are
/// not taken for failures, sessions to raise or networks to remember.

@ProviderFor(ObfuscationTuningActive)
final obfuscationTuningActiveProvider = ObfuscationTuningActiveProvider._();

/// Set while the obfuscation autotune owns the tunnel, so its candidates are
/// not taken for failures, sessions to raise or networks to remember.
final class ObfuscationTuningActiveProvider
    extends $NotifierProvider<ObfuscationTuningActive, bool> {
  /// Set while the obfuscation autotune owns the tunnel, so its candidates are
  /// not taken for failures, sessions to raise or networks to remember.
  ObfuscationTuningActiveProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'obfuscationTuningActiveProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$obfuscationTuningActiveHash();

  @$internal
  @override
  ObfuscationTuningActive create() => ObfuscationTuningActive();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$obfuscationTuningActiveHash() =>
    r'c32521dfdaedd07ecdfe223ee74a49e4d8f58205';

/// Set while the obfuscation autotune owns the tunnel, so its candidates are
/// not taken for failures, sessions to raise or networks to remember.

abstract class _$ObfuscationTuningActive extends $Notifier<bool> {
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

/// The decisions still open: the counters come for them with the window hidden
/// too.

@ProviderFor(CountedDecisions)
final countedDecisionsProvider = CountedDecisionsProvider._();

/// The decisions still open: the counters come for them with the window hidden
/// too.
final class CountedDecisionsProvider
    extends $NotifierProvider<CountedDecisions, Set<CountedDecision>> {
  /// The decisions still open: the counters come for them with the window hidden
  /// too.
  CountedDecisionsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'countedDecisionsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$countedDecisionsHash();

  @$internal
  @override
  CountedDecisions create() => CountedDecisions();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<CountedDecision> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<CountedDecision>>(value),
    );
  }
}

String _$countedDecisionsHash() => r'30b7948f1ddf26219243f267072c2a362f60d7f2';

/// The decisions still open: the counters come for them with the window hidden
/// too.

abstract class _$CountedDecisions extends $Notifier<Set<CountedDecision>> {
  Set<CountedDecision> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<CountedDecision>, Set<CountedDecision>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<CountedDecision>, Set<CountedDecision>>,
              Set<CountedDecision>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(ConnectingStageController)
final connectingStageControllerProvider = ConnectingStageControllerProvider._();

final class ConnectingStageControllerProvider
    extends $NotifierProvider<ConnectingStageController, ConnectingStage> {
  ConnectingStageControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectingStageControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectingStageControllerHash();

  @$internal
  @override
  ConnectingStageController create() => ConnectingStageController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ConnectingStage value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ConnectingStage>(value),
    );
  }
}

String _$connectingStageControllerHash() =>
    r'85952d63e337177365ae4d09a2673ea8a7cdac81';

abstract class _$ConnectingStageController extends $Notifier<ConnectingStage> {
  ConnectingStage build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ConnectingStage, ConnectingStage>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ConnectingStage, ConnectingStage>,
              ConnectingStage,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The last tunnel failure, kept until the next attempt.

@ProviderFor(TunnelFailureController)
final tunnelFailureControllerProvider = TunnelFailureControllerProvider._();

/// The last tunnel failure, kept until the next attempt.
final class TunnelFailureControllerProvider
    extends $NotifierProvider<TunnelFailureController, AppFailure?> {
  /// The last tunnel failure, kept until the next attempt.
  TunnelFailureControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelFailureControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelFailureControllerHash();

  @$internal
  @override
  TunnelFailureController create() => TunnelFailureController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppFailure? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppFailure?>(value),
    );
  }
}

String _$tunnelFailureControllerHash() =>
    r'651996690ef78a936541c69586ec6e2cd389afc6';

/// The last tunnel failure, kept until the next attempt.

abstract class _$TunnelFailureController extends $Notifier<AppFailure?> {
  AppFailure? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppFailure?, AppFailure?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppFailure?, AppFailure?>,
              AppFailure?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(TunnelStatisticsController)
final tunnelStatisticsControllerProvider =
    TunnelStatisticsControllerProvider._();

final class TunnelStatisticsControllerProvider
    extends $NotifierProvider<TunnelStatisticsController, TunnelStatistics> {
  TunnelStatisticsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelStatisticsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelStatisticsControllerHash();

  @$internal
  @override
  TunnelStatisticsController create() => TunnelStatisticsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TunnelStatistics value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TunnelStatistics>(value),
    );
  }
}

String _$tunnelStatisticsControllerHash() =>
    r'b86dd08e52f5c437201c87b30c640f6ad50179e9';

abstract class _$TunnelStatisticsController
    extends $Notifier<TunnelStatistics> {
  TunnelStatistics build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TunnelStatistics, TunnelStatistics>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TunnelStatistics, TunnelStatistics>,
              TunnelStatistics,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The session's last [capacity] samples, fed whether the chart is on screen
/// or not.

@ProviderFor(TrafficHistoryController)
final trafficHistoryControllerProvider = TrafficHistoryControllerProvider._();

/// The session's last [capacity] samples, fed whether the chart is on screen
/// or not.
final class TrafficHistoryControllerProvider
    extends $NotifierProvider<TrafficHistoryController, TrafficHistory> {
  /// The session's last [capacity] samples, fed whether the chart is on screen
  /// or not.
  TrafficHistoryControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'trafficHistoryControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$trafficHistoryControllerHash();

  @$internal
  @override
  TrafficHistoryController create() => TrafficHistoryController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TrafficHistory value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TrafficHistory>(value),
    );
  }
}

String _$trafficHistoryControllerHash() =>
    r'97131ade32d974af9f4dddf26baf1631b601e7e5';

/// The session's last [capacity] samples, fed whether the chart is on screen
/// or not.

abstract class _$TrafficHistoryController extends $Notifier<TrafficHistory> {
  TrafficHistory build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TrafficHistory, TrafficHistory>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TrafficHistory, TrafficHistory>,
              TrafficHistory,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Where the name rules get names from. Its own provider: it changes about
/// once a session while the samples arrive every second.

@ProviderFor(nameSource)
final nameSourceProvider = NameSourceProvider._();

/// Where the name rules get names from. Its own provider: it changes about
/// once a session while the samples arrive every second.

final class NameSourceProvider
    extends $FunctionalProvider<NameSource, NameSource, NameSource>
    with $Provider<NameSource> {
  /// Where the name rules get names from. Its own provider: it changes about
  /// once a session while the samples arrive every second.
  NameSourceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'nameSourceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nameSourceHash();

  @$internal
  @override
  $ProviderElement<NameSource> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  NameSource create(Ref ref) {
    return nameSource(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NameSource value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NameSource>(value),
    );
  }
}

String _$nameSourceHash() => r'2a70a2cdf5def98885f0b6c6eb1ff261503add25';

/// Flows a rule could not read for a name, which took the default direction.

@ProviderFor(unruledFlows)
final unruledFlowsProvider = UnruledFlowsProvider._();

/// Flows a rule could not read for a name, which took the default direction.

final class UnruledFlowsProvider extends $FunctionalProvider<int, int, int>
    with $Provider<int> {
  /// Flows a rule could not read for a name, which took the default direction.
  UnruledFlowsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'unruledFlowsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$unruledFlowsHash();

  @$internal
  @override
  $ProviderElement<int> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  int create(Ref ref) {
    return unruledFlows(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$unruledFlowsHash() => r'212ffe39b1df6c3a2da601ae416d82eff5d35b1c';

@ProviderFor(ConnectionDurationController)
final connectionDurationControllerProvider =
    ConnectionDurationControllerProvider._();

final class ConnectionDurationControllerProvider
    extends $NotifierProvider<ConnectionDurationController, Duration> {
  ConnectionDurationControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectionDurationControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectionDurationControllerHash();

  @$internal
  @override
  ConnectionDurationController create() => ConnectionDurationController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration>(value),
    );
  }
}

String _$connectionDurationControllerHash() =>
    r'e3c74628909e907c7f0dc59510f0b1180769b256';

abstract class _$ConnectionDurationController extends $Notifier<Duration> {
  Duration build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Duration, Duration>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Duration, Duration>,
              Duration,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Wired at the composition root only: a widget test that raises a tunnel must
/// not send a query.

@ProviderFor(nameProbe)
final nameProbeProvider = NameProbeProvider._();

/// Wired at the composition root only: a widget test that raises a tunnel must
/// not send a query.

final class NameProbeProvider
    extends $FunctionalProvider<NameProbe?, NameProbe?, NameProbe?>
    with $Provider<NameProbe?> {
  /// Wired at the composition root only: a widget test that raises a tunnel must
  /// not send a query.
  NameProbeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'nameProbeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$nameProbeHash();

  @$internal
  @override
  $ProviderElement<NameProbe?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  NameProbe? create(Ref ref) {
    return nameProbe(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(NameProbe? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<NameProbe?>(value),
    );
  }
}

String _$nameProbeHash() => r'4fc8c2948ac3ce564bc58c53a97968b91da35d7b';

/// Whether names resolve under the tunnel, or null with no tunnel or no answer
/// yet. Asked once a session has settled, after [namesSettleDelay], and false
/// only once every one of [namesRetryDelays] has failed too.

@ProviderFor(namesResolveUnderTunnel)
final namesResolveUnderTunnelProvider = NamesResolveUnderTunnelProvider._();

/// Whether names resolve under the tunnel, or null with no tunnel or no answer
/// yet. Asked once a session has settled, after [namesSettleDelay], and false
/// only once every one of [namesRetryDelays] has failed too.

final class NamesResolveUnderTunnelProvider
    extends $FunctionalProvider<AsyncValue<bool?>, bool?, FutureOr<bool?>>
    with $FutureModifier<bool?>, $FutureProvider<bool?> {
  /// Whether names resolve under the tunnel, or null with no tunnel or no answer
  /// yet. Asked once a session has settled, after [namesSettleDelay], and false
  /// only once every one of [namesRetryDelays] has failed too.
  NamesResolveUnderTunnelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'namesResolveUnderTunnelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$namesResolveUnderTunnelHash();

  @$internal
  @override
  $FutureProviderElement<bool?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool?> create(Ref ref) {
    return namesResolveUnderTunnel(ref);
  }
}

String _$namesResolveUnderTunnelHash() =>
    r'f655a115d80dcf9b5b37b56bf5694d3de4a21d73';
