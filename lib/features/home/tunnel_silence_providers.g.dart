// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tunnel_silence_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The exit of the active server's default container, or null when unchained.

@ProviderFor(sessionChain)
final sessionChainProvider = SessionChainProvider._();

/// The exit of the active server's default container, or null when unchained.

final class SessionChainProvider
    extends $FunctionalProvider<MultihopExit?, MultihopExit?, MultihopExit?>
    with $Provider<MultihopExit?> {
  /// The exit of the active server's default container, or null when unchained.
  SessionChainProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sessionChainProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sessionChainHash();

  @$internal
  @override
  $ProviderElement<MultihopExit?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  MultihopExit? create(Ref ref) {
    return sessionChain(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MultihopExit? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MultihopExit?>(value),
    );
  }
}

String _$sessionChainHash() => r'a00e5b105dfd46e7a643620c1ffff41b46ba8634';

/// Whether a chained tunnel carries nothing back: the entry answers and the
/// handshake is fresh while the exit is gone, which nothing else can see.

@ProviderFor(TunnelSilence)
final tunnelSilenceProvider = TunnelSilenceProvider._();

/// Whether a chained tunnel carries nothing back: the entry answers and the
/// handshake is fresh while the exit is gone, which nothing else can see.
final class TunnelSilenceProvider
    extends $NotifierProvider<TunnelSilence, bool> {
  /// Whether a chained tunnel carries nothing back: the entry answers and the
  /// handshake is fresh while the exit is gone, which nothing else can see.
  TunnelSilenceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelSilenceProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelSilenceHash();

  @$internal
  @override
  TunnelSilence create() => TunnelSilence();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$tunnelSilenceHash() => r'47eff028be4578ffde9d91acd5aae66d3c914439';

/// Whether a chained tunnel carries nothing back: the entry answers and the
/// handshake is fresh while the exit is gone, which nothing else can see.

abstract class _$TunnelSilence extends $Notifier<bool> {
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

/// Catches XRay: the WireGuard family is not connected before its first
/// handshake, and chains and fallback walks have their own verdicts.

@ProviderFor(UnansweredSession)
final unansweredSessionProvider = UnansweredSessionProvider._();

/// Catches XRay: the WireGuard family is not connected before its first
/// handshake, and chains and fallback walks have their own verdicts.
final class UnansweredSessionProvider
    extends $NotifierProvider<UnansweredSession, bool> {
  /// Catches XRay: the WireGuard family is not connected before its first
  /// handshake, and chains and fallback walks have their own verdicts.
  UnansweredSessionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'unansweredSessionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$unansweredSessionHash();

  @$internal
  @override
  UnansweredSession create() => UnansweredSession();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$unansweredSessionHash() => r'9512e50034bd4268c9623cafce99733f8476bb46';

/// Catches XRay: the WireGuard family is not connected before its first
/// handshake, and chains and fallback walks have their own verdicts.

abstract class _$UnansweredSession extends $Notifier<bool> {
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
