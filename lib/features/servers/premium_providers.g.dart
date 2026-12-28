// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'premium_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// A seam, so tests meet a gateway in memory.

@ProviderFor(premiumGateway)
final premiumGatewayProvider = PremiumGatewayProvider._();

/// A seam, so tests meet a gateway in memory.

final class PremiumGatewayProvider
    extends $FunctionalProvider<PremiumGateway, PremiumGateway, PremiumGateway>
    with $Provider<PremiumGateway> {
  /// A seam, so tests meet a gateway in memory.
  PremiumGatewayProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'premiumGatewayProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$premiumGatewayHash();

  @$internal
  @override
  $ProviderElement<PremiumGateway> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PremiumGateway create(Ref ref) {
    return premiumGateway(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PremiumGateway value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PremiumGateway>(value),
    );
  }
}

String _$premiumGatewayHash() => r'6e062df8de6460af289b922e59e58f3951b31f9e';

/// A seam, so a widget test can offer Premium in a build without the key.

@ProviderFor(premiumOffered)
final premiumOfferedProvider = PremiumOfferedProvider._();

/// A seam, so a widget test can offer Premium in a build without the key.

final class PremiumOfferedProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// A seam, so a widget test can offer Premium in a build without the key.
  PremiumOfferedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'premiumOfferedProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$premiumOfferedHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return premiumOffered(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$premiumOfferedHash() => r'b099644722fcd70ef180efd05c00bb32028037a8';

/// Not retried: a request waits on it, and [PremiumController] reads the file
/// again on its next attempt.

@ProviderFor(premiumInstallation)
final premiumInstallationProvider = PremiumInstallationProvider._();

/// Not retried: a request waits on it, and [PremiumController] reads the file
/// again on its next attempt.

final class PremiumInstallationProvider
    extends $FunctionalProvider<AsyncValue<String>, String, FutureOr<String>>
    with $FutureModifier<String>, $FutureProvider<String> {
  /// Not retried: a request waits on it, and [PremiumController] reads the file
  /// again on its next attempt.
  PremiumInstallationProvider._()
    : super(
        from: null,
        argument: null,
        retry: _noRetry,
        name: r'premiumInstallationProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$premiumInstallationHash();

  @$internal
  @override
  $FutureProviderElement<String> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String> create(Ref ref) {
    return premiumInstallation(ref);
  }
}

String _$premiumInstallationHash() =>
    r'8515ae50b783c3c7dea2cc395ce6db2d26b07afe';

@ProviderFor(premiumKeys)
final premiumKeysProvider = PremiumKeysProvider._();

final class PremiumKeysProvider
    extends
        $FunctionalProvider<
          AsyncValue<PremiumKeys>,
          PremiumKeys,
          FutureOr<PremiumKeys>
        >
    with $FutureModifier<PremiumKeys>, $FutureProvider<PremiumKeys> {
  PremiumKeysProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'premiumKeysProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$premiumKeysHash();

  @$internal
  @override
  $FutureProviderElement<PremiumKeys> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<PremiumKeys> create(Ref ref) {
    return premiumKeys(ref);
  }
}

String _$premiumKeysHash() => r'7cd24530415ea746f2ae9ed161b2c485103847bb';

/// Whom each country's file of [groupId] was handed to, by country.

@ProviderFor(premiumFileLabels)
final premiumFileLabelsProvider = PremiumFileLabelsFamily._();

/// Whom each country's file of [groupId] was handed to, by country.

final class PremiumFileLabelsProvider
    extends
        $FunctionalProvider<
          AsyncValue<Map<String, PremiumFileLabel>>,
          Map<String, PremiumFileLabel>,
          FutureOr<Map<String, PremiumFileLabel>>
        >
    with
        $FutureModifier<Map<String, PremiumFileLabel>>,
        $FutureProvider<Map<String, PremiumFileLabel>> {
  /// Whom each country's file of [groupId] was handed to, by country.
  PremiumFileLabelsProvider._({
    required PremiumFileLabelsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'premiumFileLabelsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$premiumFileLabelsHash();

  @override
  String toString() {
    return r'premiumFileLabelsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<Map<String, PremiumFileLabel>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Map<String, PremiumFileLabel>> create(Ref ref) {
    final argument = this.argument as String;
    return premiumFileLabels(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is PremiumFileLabelsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$premiumFileLabelsHash() => r'bbcb168e470eb812477e0cb5c32748dd84cfcd95';

/// Whom each country's file of [groupId] was handed to, by country.

final class PremiumFileLabelsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<Map<String, PremiumFileLabel>>,
          String
        > {
  PremiumFileLabelsFamily._()
    : super(
        retry: null,
        name: r'premiumFileLabelsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Whom each country's file of [groupId] was handed to, by country.

  PremiumFileLabelsProvider call(String groupId) =>
      PremiumFileLabelsProvider._(argument: groupId, from: this);

  @override
  String toString() => r'premiumFileLabelsProvider';
}

/// The ids of the Premium groups something is being done to right now. One
/// change at a time per group, as an issue spends a device slot. A read runs
/// beside it, since it touches only the account.

@ProviderFor(PremiumController)
final premiumControllerProvider = PremiumControllerProvider._();

/// The ids of the Premium groups something is being done to right now. One
/// change at a time per group, as an issue spends a device slot. A read runs
/// beside it, since it touches only the account.
final class PremiumControllerProvider
    extends $NotifierProvider<PremiumController, Set<String>> {
  /// The ids of the Premium groups something is being done to right now. One
  /// change at a time per group, as an issue spends a device slot. A read runs
  /// beside it, since it touches only the account.
  PremiumControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'premiumControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$premiumControllerHash();

  @$internal
  @override
  PremiumController create() => PremiumController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$premiumControllerHash() => r'b9ba09e0e7cd6bf001cbbbe291f908daf256be4c';

/// The ids of the Premium groups something is being done to right now. One
/// change at a time per group, as an issue spends a device slot. A read runs
/// beside it, since it touches only the account.

abstract class _$PremiumController extends $Notifier<Set<String>> {
  Set<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<String>, Set<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<String>, Set<String>>,
              Set<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
