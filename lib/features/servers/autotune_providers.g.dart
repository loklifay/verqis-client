// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'autotune_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// How long a candidate is given to shake hands: the measured threshold.
/// The run and its time estimate read it here alike.

@ProviderFor(tuningRiseWindow)
final tuningRiseWindowProvider = TuningRiseWindowProvider._();

/// How long a candidate is given to shake hands: the measured threshold.
/// The run and its time estimate read it here alike.

final class TuningRiseWindowProvider
    extends $FunctionalProvider<Duration, Duration, Duration>
    with $Provider<Duration> {
  /// How long a candidate is given to shake hands: the measured threshold.
  /// The run and its time estimate read it here alike.
  TuningRiseWindowProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tuningRiseWindowProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tuningRiseWindowHash();

  @$internal
  @override
  $ProviderElement<Duration> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Duration create(Ref ref) {
    return tuningRiseWindow(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Duration value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Duration>(value),
    );
  }
}

String _$tuningRiseWindowHash() => r'22ed11f066f867aab2b1b6e4acc2e203639c929c';

/// The config a candidate set raises. Built here so the settings it watches
/// do not rebuild the run and wipe its progress. [settings] is JSON: a family key by value.

@ProviderFor(tuningCandidateConfig)
final tuningCandidateConfigProvider = TuningCandidateConfigFamily._();

/// The config a candidate set raises. Built here so the settings it watches
/// do not rebuild the run and wipe its progress. [settings] is JSON: a family key by value.

final class TuningCandidateConfigProvider
    extends
        $FunctionalProvider<
          Map<String, Object?>?,
          Map<String, Object?>?,
          Map<String, Object?>?
        >
    with $Provider<Map<String, Object?>?> {
  /// The config a candidate set raises. Built here so the settings it watches
  /// do not rebuild the run and wipe its progress. [settings] is JSON: a family key by value.
  TuningCandidateConfigProvider._({
    required TuningCandidateConfigFamily super.from,
    required (String, String, String) super.argument,
  }) : super(
         retry: null,
         name: r'tuningCandidateConfigProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$tuningCandidateConfigHash();

  @override
  String toString() {
    return r'tuningCandidateConfigProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $ProviderElement<Map<String, Object?>?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Map<String, Object?>? create(Ref ref) {
    final argument = this.argument as (String, String, String);
    return tuningCandidateConfig(ref, argument.$1, argument.$2, argument.$3);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, Object?>? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, Object?>?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is TuningCandidateConfigProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$tuningCandidateConfigHash() =>
    r'c340583816032aef965e85b10d8822620a268dc8';

/// The config a candidate set raises. Built here so the settings it watches
/// do not rebuild the run and wipe its progress. [settings] is JSON: a family key by value.

final class TuningCandidateConfigFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Map<String, Object?>?,
          (String, String, String)
        > {
  TuningCandidateConfigFamily._()
    : super(
        retry: null,
        name: r'tuningCandidateConfigProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The config a candidate set raises. Built here so the settings it watches
  /// do not rebuild the run and wipe its progress. [settings] is JSON: a family key by value.

  TuningCandidateConfigProvider call(
    String serverId,
    String containerName,
    String settings,
  ) => TuningCandidateConfigProvider._(
    argument: (serverId, containerName, settings),
    from: this,
  );

  @override
  String toString() => r'tuningCandidateConfigProvider';
}

@ProviderFor(tunnelDownloader)
final tunnelDownloaderProvider = TunnelDownloaderProvider._();

final class TunnelDownloaderProvider
    extends
        $FunctionalProvider<
          TunnelDownloader,
          TunnelDownloader,
          TunnelDownloader
        >
    with $Provider<TunnelDownloader> {
  TunnelDownloaderProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tunnelDownloaderProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tunnelDownloaderHash();

  @$internal
  @override
  $ProviderElement<TunnelDownloader> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  TunnelDownloader create(Ref ref) {
    return tunnelDownloader(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TunnelDownloader value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TunnelDownloader>(value),
    );
  }
}

String _$tunnelDownloaderHash() => r'ee4735ec9563d2de113f95acfd362de29409778e';

@ProviderFor(TuningCriteriaController)
final tuningCriteriaControllerProvider = TuningCriteriaControllerProvider._();

final class TuningCriteriaControllerProvider
    extends $NotifierProvider<TuningCriteriaController, TuningCriteria> {
  TuningCriteriaControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tuningCriteriaControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tuningCriteriaControllerHash();

  @$internal
  @override
  TuningCriteriaController create() => TuningCriteriaController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TuningCriteria value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TuningCriteria>(value),
    );
  }
}

String _$tuningCriteriaControllerHash() =>
    r'75e10035914d35f84ad6cc0ed18b3f63eb735014';

abstract class _$TuningCriteriaController extends $Notifier<TuningCriteria> {
  TuningCriteria build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TuningCriteria, TuningCriteria>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TuningCriteria, TuningCriteria>,
              TuningCriteria,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(TuningJournalController)
final tuningJournalControllerProvider = TuningJournalControllerProvider._();

final class TuningJournalControllerProvider
    extends $AsyncNotifierProvider<TuningJournalController, TuningJournal> {
  TuningJournalControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tuningJournalControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tuningJournalControllerHash();

  @$internal
  @override
  TuningJournalController create() => TuningJournalController();
}

String _$tuningJournalControllerHash() =>
    r'8e8e1d913f652f456f9dc7ff8470eed7e013c8d1';

abstract class _$TuningJournalController extends $AsyncNotifier<TuningJournal> {
  FutureOr<TuningJournal> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<TuningJournal>, TuningJournal>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<TuningJournal>, TuningJournal>,
              AsyncValue<TuningJournal>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The one run that may cycle the tunnel, held until its cleanup has ended.
/// Two runs would raise and drop the same VPN.

@ProviderFor(TuningOwner)
final tuningOwnerProvider = TuningOwnerProvider._();

/// The one run that may cycle the tunnel, held until its cleanup has ended.
/// Two runs would raise and drop the same VPN.
final class TuningOwnerProvider
    extends $NotifierProvider<TuningOwner, Object?> {
  /// The one run that may cycle the tunnel, held until its cleanup has ended.
  /// Two runs would raise and drop the same VPN.
  TuningOwnerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tuningOwnerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tuningOwnerHash();

  @$internal
  @override
  TuningOwner create() => TuningOwner();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Object? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Object?>(value),
    );
  }
}

String _$tuningOwnerHash() => r'dd1b081216421068f5f31df06ca82f2cb1bf1430';

/// The one run that may cycle the tunnel, held until its cleanup has ended.
/// Two runs would raise and drop the same VPN.

abstract class _$TuningOwner extends $Notifier<Object?> {
  Object? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Object?, Object?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Object?, Object?>,
              Object?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Owns the tunnel for the whole run: rolling a set over needs it down,
/// measuring needs it up, so it cycles per candidate.

@ProviderFor(ObfuscationTuningController)
final obfuscationTuningControllerProvider =
    ObfuscationTuningControllerFamily._();

/// Owns the tunnel for the whole run: rolling a set over needs it down,
/// measuring needs it up, so it cycles per candidate.
final class ObfuscationTuningControllerProvider
    extends $NotifierProvider<ObfuscationTuningController, TuningProgress> {
  /// Owns the tunnel for the whole run: rolling a set over needs it down,
  /// measuring needs it up, so it cycles per candidate.
  ObfuscationTuningControllerProvider._({
    required ObfuscationTuningControllerFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'obfuscationTuningControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$obfuscationTuningControllerHash();

  @override
  String toString() {
    return r'obfuscationTuningControllerProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  ObfuscationTuningController create() => ObfuscationTuningController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(TuningProgress value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<TuningProgress>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ObfuscationTuningControllerProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$obfuscationTuningControllerHash() =>
    r'8bcb2af993853c21223ad1dd6aaeddce512d0264';

/// Owns the tunnel for the whole run: rolling a set over needs it down,
/// measuring needs it up, so it cycles per candidate.

final class ObfuscationTuningControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          ObfuscationTuningController,
          TuningProgress,
          TuningProgress,
          TuningProgress,
          (String, String)
        > {
  ObfuscationTuningControllerFamily._()
    : super(
        retry: null,
        name: r'obfuscationTuningControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Owns the tunnel for the whole run: rolling a set over needs it down,
  /// measuring needs it up, so it cycles per candidate.

  ObfuscationTuningControllerProvider call(
    String serverId,
    String containerName,
  ) => ObfuscationTuningControllerProvider._(
    argument: (serverId, containerName),
    from: this,
  );

  @override
  String toString() => r'obfuscationTuningControllerProvider';
}

/// Owns the tunnel for the whole run: rolling a set over needs it down,
/// measuring needs it up, so it cycles per candidate.

abstract class _$ObfuscationTuningController extends $Notifier<TuningProgress> {
  late final _$args = ref.$arg as (String, String);
  String get serverId => _$args.$1;
  String get containerName => _$args.$2;

  TuningProgress build(String serverId, String containerName);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<TuningProgress, TuningProgress>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<TuningProgress, TuningProgress>,
              TuningProgress,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}
