// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'dns_pair_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null until a field or a preset departs from the stored pair. It lives with
/// the screen and belongs to one profile's own section.

@ProviderFor(ResolverPairDraft)
final resolverPairDraftProvider = ResolverPairDraftProvider._();

/// Null until a field or a preset departs from the stored pair. It lives with
/// the screen and belongs to one profile's own section.
final class ResolverPairDraftProvider
    extends $NotifierProvider<ResolverPairDraft, TypedResolverPair?> {
  /// Null until a field or a preset departs from the stored pair. It lives with
  /// the screen and belongs to one profile's own section.
  ResolverPairDraftProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resolverPairDraftProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resolverPairDraftHash();

  @$internal
  @override
  ResolverPairDraft create() => ResolverPairDraft();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TypedResolverPair? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TypedResolverPair?>(value),
    );
  }
}

String _$resolverPairDraftHash() => r'6b9ba71cd835c25b33dce75f635912f1945a7d54';

/// Null until a field or a preset departs from the stored pair. It lives with
/// the screen and belongs to one profile's own section.

abstract class _$ResolverPairDraft extends $Notifier<TypedResolverPair?> {
  TypedResolverPair? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TypedResolverPair?, TypedResolverPair?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TypedResolverPair?, TypedResolverPair?>,
              TypedResolverPair?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(pendingResolverPair)
final pendingResolverPairProvider = PendingResolverPairProvider._();

final class PendingResolverPairProvider
    extends
        $FunctionalProvider<
          PendingResolverPair?,
          PendingResolverPair?,
          PendingResolverPair?
        >
    with $Provider<PendingResolverPair?> {
  PendingResolverPairProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pendingResolverPairProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pendingResolverPairHash();

  @$internal
  @override
  $ProviderElement<PendingResolverPair?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  PendingResolverPair? create(Ref ref) {
    return pendingResolverPair(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PendingResolverPair? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PendingResolverPair?>(value),
    );
  }
}

String _$pendingResolverPairHash() =>
    r'367fcfad6bd08ffb7214c25d2e9f945ebabc1600';

/// The phone's router speaks no QUIC, and neither does an older service.

@ProviderFor(quicPairChecked)
final quicPairCheckedProvider = QuicPairCheckedProvider._();

/// The phone's router speaks no QUIC, and neither does an older service.

final class QuicPairCheckedProvider
    extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// The phone's router speaks no QUIC, and neither does an older service.
  QuicPairCheckedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'quicPairCheckedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$quicPairCheckedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return quicPairChecked(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$quicPairCheckedHash() => r'680fdadc936c7f4e7c294f81f90da4fb5f170001';

/// Checks the pending pair. The reading goes with the pair and the transport
/// too.

@ProviderFor(ResolverPairCheck)
final resolverPairCheckProvider = ResolverPairCheckProvider._();

/// Checks the pending pair. The reading goes with the pair and the transport
/// too.
final class ResolverPairCheckProvider
    extends $NotifierProvider<ResolverPairCheck, ResolverPairReading?> {
  /// Checks the pending pair. The reading goes with the pair and the transport
  /// too.
  ResolverPairCheckProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resolverPairCheckProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resolverPairCheckHash();

  @$internal
  @override
  ResolverPairCheck create() => ResolverPairCheck();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ResolverPairReading? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ResolverPairReading?>(value),
    );
  }
}

String _$resolverPairCheckHash() => r'bdabee70485ba5178e3f85ec283b8e251aa43036';

/// Checks the pending pair. The reading goes with the pair and the transport
/// too.

abstract class _$ResolverPairCheck extends $Notifier<ResolverPairReading?> {
  ResolverPairReading? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ResolverPairReading?, ResolverPairReading?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ResolverPairReading?, ResolverPairReading?>,
              ResolverPairReading?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(transportTrial)
final transportTrialProvider = TransportTrialFamily._();

final class TransportTrialProvider
    extends $FunctionalProvider<TransportTrial, TransportTrial, TransportTrial>
    with $Provider<TransportTrial> {
  TransportTrialProvider._({
    required TransportTrialFamily super.from,
    required DnsTransport super.argument,
  }) : super(
         retry: null,
         name: r'transportTrialProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$transportTrialHash();

  @override
  String toString() {
    return r'transportTrialProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<TransportTrial> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TransportTrial create(Ref ref) {
    final argument = this.argument as DnsTransport;
    return transportTrial(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TransportTrial value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TransportTrial>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is TransportTrialProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$transportTrialHash() => r'533f2807d876c58b7a6950b41b414a5e097c0264';

final class TransportTrialFamily extends $Family
    with $FunctionalFamilyOverride<TransportTrial, DnsTransport> {
  TransportTrialFamily._()
    : super(
        retry: null,
        name: r'transportTrialProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  TransportTrialProvider call(DnsTransport transport) =>
      TransportTrialProvider._(argument: transport, from: this);

  @override
  String toString() => r'transportTrialProvider';
}

@ProviderFor(TransportCheck)
final transportCheckProvider = TransportCheckFamily._();

final class TransportCheckProvider
    extends $NotifierProvider<TransportCheck, ResolverPairReading?> {
  TransportCheckProvider._({
    required TransportCheckFamily super.from,
    required DnsTransport super.argument,
  }) : super(
         retry: null,
         name: r'transportCheckProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$transportCheckHash();

  @override
  String toString() {
    return r'transportCheckProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  TransportCheck create() => TransportCheck();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ResolverPairReading? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ResolverPairReading?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is TransportCheckProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$transportCheckHash() => r'22f74a2cff200c3054d55d7ab105011db7333f12';

final class TransportCheckFamily extends $Family
    with
        $ClassFamilyOverride<
          TransportCheck,
          ResolverPairReading?,
          ResolverPairReading?,
          ResolverPairReading?,
          DnsTransport
        > {
  TransportCheckFamily._()
    : super(
        retry: null,
        name: r'transportCheckProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  TransportCheckProvider call(DnsTransport transport) =>
      TransportCheckProvider._(argument: transport, from: this);

  @override
  String toString() => r'transportCheckProvider';
}

abstract class _$TransportCheck extends $Notifier<ResolverPairReading?> {
  late final _$args = ref.$arg as DnsTransport;
  DnsTransport get transport => _$args;

  ResolverPairReading? build(DnsTransport transport);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ResolverPairReading?, ResolverPairReading?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ResolverPairReading?, ResolverPairReading?>,
              ResolverPairReading?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
