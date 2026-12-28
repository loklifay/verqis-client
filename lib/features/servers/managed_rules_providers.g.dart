// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'managed_rules_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Wired at the composition root only: a widget test that raises a tunnel
/// must not reach out.

@ProviderFor(managedRulesFetch)
final managedRulesFetchProvider = ManagedRulesFetchProvider._();

/// Wired at the composition root only: a widget test that raises a tunnel
/// must not reach out.

final class ManagedRulesFetchProvider
    extends
        $FunctionalProvider<
          ManagedRulesFetch?,
          ManagedRulesFetch?,
          ManagedRulesFetch?
        >
    with $Provider<ManagedRulesFetch?> {
  /// Wired at the composition root only: a widget test that raises a tunnel
  /// must not reach out.
  ManagedRulesFetchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'managedRulesFetchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$managedRulesFetchHash();

  @$internal
  @override
  $ProviderElement<ManagedRulesFetch?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ManagedRulesFetch? create(Ref ref) {
    return managedRulesFetch(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ManagedRulesFetch? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ManagedRulesFetch?>(value),
    );
  }
}

String _$managedRulesFetchHash() => r'5f378aa9493c7febfdfb8f19b1c5d7e3ecd4c156';

/// Asked once a session of a key that carries the mark has settled. A silent
/// server changes nothing held.

@ProviderFor(managedRulesArrival)
final managedRulesArrivalProvider = ManagedRulesArrivalProvider._();

/// Asked once a session of a key that carries the mark has settled. A silent
/// server changes nothing held.

final class ManagedRulesArrivalProvider
    extends
        $FunctionalProvider<
          AsyncValue<ManagedRulesOffer?>,
          ManagedRulesOffer?,
          FutureOr<ManagedRulesOffer?>
        >
    with
        $FutureModifier<ManagedRulesOffer?>,
        $FutureProvider<ManagedRulesOffer?> {
  /// Asked once a session of a key that carries the mark has settled. A silent
  /// server changes nothing held.
  ManagedRulesArrivalProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'managedRulesArrivalProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$managedRulesArrivalHash();

  @$internal
  @override
  $FutureProviderElement<ManagedRulesOffer?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ManagedRulesOffer?> create(Ref ref) {
    return managedRulesArrival(ref);
  }
}

String _$managedRulesArrivalHash() =>
    r'b2edf5f53726248f628f5b086f802b3a50b6da1d';
