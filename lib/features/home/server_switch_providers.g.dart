// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_switch_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// How long a server switched to has to answer: the handshake threshold.

@ProviderFor(serverSwitchWindow)
final serverSwitchWindowProvider = ServerSwitchWindowProvider._();

/// How long a server switched to has to answer: the handshake threshold.

final class ServerSwitchWindowProvider
    extends $FunctionalProvider<Duration, Duration, Duration>
    with $Provider<Duration> {
  /// How long a server switched to has to answer: the handshake threshold.
  ServerSwitchWindowProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverSwitchWindowProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverSwitchWindowHash();

  @$internal
  @override
  $ProviderElement<Duration> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration create(Ref ref) {
    return serverSwitchWindow(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration>(value),
    );
  }
}

String _$serverSwitchWindowHash() =>
    r'dd8edee70c42fa22c20466922d5f7aceae0b38e5';

/// Watches the server a live switch moved to: silence within the handshake
/// threshold returns the session to the previous one. Counters run on across
/// the switch, so they are read against their value at the switch.

@ProviderFor(ServerSwitchWatch)
final serverSwitchWatchProvider = ServerSwitchWatchProvider._();

/// Watches the server a live switch moved to: silence within the handshake
/// threshold returns the session to the previous one. Counters run on across
/// the switch, so they are read against their value at the switch.
final class ServerSwitchWatchProvider
    extends $NotifierProvider<ServerSwitchWatch, SwitchRolledBack?> {
  /// Watches the server a live switch moved to: silence within the handshake
  /// threshold returns the session to the previous one. Counters run on across
  /// the switch, so they are read against their value at the switch.
  ServerSwitchWatchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverSwitchWatchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverSwitchWatchHash();

  @$internal
  @override
  ServerSwitchWatch create() => ServerSwitchWatch();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SwitchRolledBack? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SwitchRolledBack?>(value),
    );
  }
}

String _$serverSwitchWatchHash() => r'260d969363289215be7fbdc7756c4ca8818cd841';

/// Watches the server a live switch moved to: silence within the handshake
/// threshold returns the session to the previous one. Counters run on across
/// the switch, so they are read against their value at the switch.

abstract class _$ServerSwitchWatch extends $Notifier<SwitchRolledBack?> {
  SwitchRolledBack? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SwitchRolledBack?, SwitchRolledBack?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SwitchRolledBack?, SwitchRolledBack?>,
              SwitchRolledBack?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Asks an XRay server past the tunnel before a live switch onto it. Other
/// protocols cannot be asked around a running tunnel and pass unasked, as does
/// a server the person chose to switch to anyway.

@ProviderFor(ServerSwitchProbe)
final serverSwitchProbeProvider = ServerSwitchProbeProvider._();

/// Asks an XRay server past the tunnel before a live switch onto it. Other
/// protocols cannot be asked around a running tunnel and pass unasked, as does
/// a server the person chose to switch to anyway.
final class ServerSwitchProbeProvider
    extends $NotifierProvider<ServerSwitchProbe, SwitchHeldBack?> {
  /// Asks an XRay server past the tunnel before a live switch onto it. Other
  /// protocols cannot be asked around a running tunnel and pass unasked, as does
  /// a server the person chose to switch to anyway.
  ServerSwitchProbeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverSwitchProbeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverSwitchProbeHash();

  @$internal
  @override
  ServerSwitchProbe create() => ServerSwitchProbe();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SwitchHeldBack? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SwitchHeldBack?>(value),
    );
  }
}

String _$serverSwitchProbeHash() => r'4369c95e4d730c3f25c2ca44693eeb07a2e7a30a';

/// Asks an XRay server past the tunnel before a live switch onto it. Other
/// protocols cannot be asked around a running tunnel and pass unasked, as does
/// a server the person chose to switch to anyway.

abstract class _$ServerSwitchProbe extends $Notifier<SwitchHeldBack?> {
  SwitchHeldBack? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SwitchHeldBack?, SwitchHeldBack?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SwitchHeldBack?, SwitchHeldBack?>,
              SwitchHeldBack?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
