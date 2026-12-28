// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'amnezia_dns_probe_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Wired at the composition root only: a widget test that raises a tunnel
/// must not wait out a probe.

@ProviderFor(resolverProbe)
final resolverProbeProvider = ResolverProbeProvider._();

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not wait out a probe.

final class ResolverProbeProvider
    extends $FunctionalProvider<ResolverProbe?, ResolverProbe?, ResolverProbe?>
    with $Provider<ResolverProbe?> {
  /// Wired at the composition root only: a widget test that raises a tunnel
  /// must not wait out a probe.
  ResolverProbeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resolverProbeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resolverProbeHash();

  @$internal
  @override
  $ProviderElement<ResolverProbe?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ResolverProbe? create(Ref ref) {
    return resolverProbe(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ResolverProbe? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ResolverProbe?>(value),
    );
  }
}

String _$resolverProbeHash() => r'20acbdce546d645543a86711e5b0ad968f81c441';

/// The digest of the session that found AmneziaDNS on its server: the notice
/// to reconnect says so for as long as that session runs.

@ProviderFor(AmneziaDnsFound)
final amneziaDnsFoundProvider = AmneziaDnsFoundProvider._();

/// The digest of the session that found AmneziaDNS on its server: the notice
/// to reconnect says so for as long as that session runs.
final class AmneziaDnsFoundProvider
    extends $NotifierProvider<AmneziaDnsFound, String?> {
  /// The digest of the session that found AmneziaDNS on its server: the notice
  /// to reconnect says so for as long as that session runs.
  AmneziaDnsFoundProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'amneziaDnsFoundProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$amneziaDnsFoundHash();

  @$internal
  @override
  AmneziaDnsFound create() => AmneziaDnsFound();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$amneziaDnsFoundHash() => r'8e632efa30f8e4e81d9c83e84e973f6ff0b4fa67';

/// The digest of the session that found AmneziaDNS on its server: the notice
/// to reconnect says so for as long as that session runs.

abstract class _$AmneziaDnsFound extends $Notifier<String?> {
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

/// Asked once a session has settled, after [namesSettleDelay] and, before it is
/// called silent, again after [namesRetryDelays], of a server no scan reaches: at the address a seeking config keeps inside the tunnel
/// ([seeksAmneziaDns]), or of the resolver the session names by.

@ProviderFor(amneziaDnsProbe)
final amneziaDnsProbeProvider = AmneziaDnsProbeProvider._();

/// Asked once a session has settled, after [namesSettleDelay] and, before it is
/// called silent, again after [namesRetryDelays], of a server no scan reaches: at the address a seeking config keeps inside the tunnel
/// ([seeksAmneziaDns]), or of the resolver the session names by.

final class AmneziaDnsProbeProvider
    extends
        $FunctionalProvider<
          AsyncValue<AmneziaDnsAnswer?>,
          AmneziaDnsAnswer?,
          FutureOr<AmneziaDnsAnswer?>
        >
    with
        $FutureModifier<AmneziaDnsAnswer?>,
        $FutureProvider<AmneziaDnsAnswer?> {
  /// Asked once a session has settled, after [namesSettleDelay] and, before it is
  /// called silent, again after [namesRetryDelays], of a server no scan reaches: at the address a seeking config keeps inside the tunnel
  /// ([seeksAmneziaDns]), or of the resolver the session names by.
  AmneziaDnsProbeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'amneziaDnsProbeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$amneziaDnsProbeHash();

  @$internal
  @override
  $FutureProviderElement<AmneziaDnsAnswer?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<AmneziaDnsAnswer?> create(Ref ref) {
    return amneziaDnsProbe(ref);
  }
}

String _$amneziaDnsProbeHash() => r'de2c7a48c5357ba2a6abbe9be5f84e312605303f';

/// One notice for both probes: a silent AmneziaDNS is why names fail, and is
/// worth saying even where the second resolver of the line still answers.

@ProviderFor(namesCheck)
final namesCheckProvider = NamesCheckProvider._();

/// One notice for both probes: a silent AmneziaDNS is why names fail, and is
/// worth saying even where the second resolver of the line still answers.

final class NamesCheckProvider
    extends
        $FunctionalProvider<
          AsyncValue<NamesCheck?>,
          NamesCheck?,
          FutureOr<NamesCheck?>
        >
    with $FutureModifier<NamesCheck?>, $FutureProvider<NamesCheck?> {
  /// One notice for both probes: a silent AmneziaDNS is why names fail, and is
  /// worth saying even where the second resolver of the line still answers.
  NamesCheckProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'namesCheckProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$namesCheckHash();

  @$internal
  @override
  $FutureProviderElement<NamesCheck?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<NamesCheck?> create(Ref ref) {
    return namesCheck(ref);
  }
}

String _$namesCheckHash() => r'f6dcb82519bfa72faa6928c5af92bb518fc6dafd';
