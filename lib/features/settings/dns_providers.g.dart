// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'dns_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Asked each time the screen opens, in one SSH session, as fail2ban counts
/// every refused login. A failing part carries its own failure.

@ProviderFor(amneziaDnsReading)
final amneziaDnsReadingProvider = AmneziaDnsReadingFamily._();

/// Asked each time the screen opens, in one SSH session, as fail2ban counts
/// every refused login. A failing part carries its own failure.

final class AmneziaDnsReadingProvider
    extends
        $FunctionalProvider<
          AsyncValue<AmneziaDnsReading>,
          AmneziaDnsReading,
          Stream<AmneziaDnsReading>
        >
    with
        $FutureModifier<AmneziaDnsReading>,
        $StreamProvider<AmneziaDnsReading> {
  /// Asked each time the screen opens, in one SSH session, as fail2ban counts
  /// every refused login. A failing part carries its own failure.
  AmneziaDnsReadingProvider._({
    required AmneziaDnsReadingFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'amneziaDnsReadingProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$amneziaDnsReadingHash();

  @override
  String toString() {
    return r'amneziaDnsReadingProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<AmneziaDnsReading> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<AmneziaDnsReading> create(Ref ref) {
    final argument = this.argument as String;
    return amneziaDnsReading(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is AmneziaDnsReadingProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$amneziaDnsReadingHash() => r'15ede2fc312f0022b03db39835c2cc66f9d9e402';

/// Asked each time the screen opens, in one SSH session, as fail2ban counts
/// every refused login. A failing part carries its own failure.

final class AmneziaDnsReadingFamily extends $Family
    with $FunctionalFamilyOverride<Stream<AmneziaDnsReading>, String> {
  AmneziaDnsReadingFamily._()
    : super(
        retry: null,
        name: r'amneziaDnsReadingProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Asked each time the screen opens, in one SSH session, as fail2ban counts
  /// every refused login. A failing part carries its own failure.

  AmneziaDnsReadingProvider call(String serverId) =>
      AmneziaDnsReadingProvider._(argument: serverId, from: this);

  @override
  String toString() => r'amneziaDnsReadingProvider';
}

@ProviderFor(DnsController)
final dnsControllerProvider = DnsControllerProvider._();

final class DnsControllerProvider
    extends $NotifierProvider<DnsController, void> {
  DnsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dnsControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dnsControllerHash();

  @$internal
  @override
  DnsController create() => DnsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$dnsControllerHash() => r'7b1a72ddb34fe670d313c1b4500907d4d1877c67';

abstract class _$DnsController extends $Notifier<void> {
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

@ProviderFor(resolverInUse)
final resolverInUseProvider = ResolverInUseProvider._();

final class ResolverInUseProvider
    extends $FunctionalProvider<ResolverInUse, ResolverInUse, ResolverInUse>
    with $Provider<ResolverInUse> {
  ResolverInUseProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resolverInUseProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resolverInUseHash();

  @$internal
  @override
  $ProviderElement<ResolverInUse> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ResolverInUse create(Ref ref) {
    return resolverInUse(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ResolverInUse value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ResolverInUse>(value),
    );
  }
}

String _$resolverInUseHash() => r'a0dace3b8942fe98268bfe970002a4a6dc38d03d';

/// The clock a resolver is timed by, held still by tests.

@ProviderFor(resolverClock)
final resolverClockProvider = ResolverClockProvider._();

/// The clock a resolver is timed by, held still by tests.

final class ResolverClockProvider
    extends
        $FunctionalProvider<
          Duration Function(),
          Duration Function(),
          Duration Function()
        >
    with $Provider<Duration Function()> {
  /// The clock a resolver is timed by, held still by tests.
  ResolverClockProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resolverClockProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resolverClockHash();

  @$internal
  @override
  $ProviderElement<Duration Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Duration Function() create(Ref ref) {
    return resolverClock(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration Function()>(value),
    );
  }
}

String _$resolverClockHash() => r'74a93ac868aee15ad1579dcc708a6a22eafbcb0a';

@ProviderFor(ResolverTimingsController)
final resolverTimingsControllerProvider = ResolverTimingsControllerProvider._();

final class ResolverTimingsControllerProvider
    extends $NotifierProvider<ResolverTimingsController, ResolverTimings> {
  ResolverTimingsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resolverTimingsControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resolverTimingsControllerHash();

  @$internal
  @override
  ResolverTimingsController create() => ResolverTimingsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ResolverTimings value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ResolverTimings>(value),
    );
  }
}

String _$resolverTimingsControllerHash() =>
    r'34a64ec9a640aa03045eeb679132405c4b9ec392';

abstract class _$ResolverTimingsController extends $Notifier<ResolverTimings> {
  ResolverTimings build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ResolverTimings, ResolverTimings>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ResolverTimings, ResolverTimings>,
              ResolverTimings,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
