// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sites_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Remembered, unlike the search and the filters.

@ProviderFor(RulesOrderController)
final rulesOrderControllerProvider = RulesOrderControllerProvider._();

/// Remembered, unlike the search and the filters.
final class RulesOrderControllerProvider
    extends $NotifierProvider<RulesOrderController, RulesOrder> {
  /// Remembered, unlike the search and the filters.
  RulesOrderControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'rulesOrderControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$rulesOrderControllerHash();

  @$internal
  @override
  RulesOrderController create() => RulesOrderController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RulesOrder value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RulesOrder>(value),
    );
  }
}

String _$rulesOrderControllerHash() =>
    r'c4ffcbe2c18d4f65578b2b563431fff8e161af38';

/// Remembered, unlike the search and the filters.

abstract class _$RulesOrderController extends $Notifier<RulesOrder> {
  RulesOrder build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<RulesOrder, RulesOrder>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<RulesOrder, RulesOrder>,
              RulesOrder,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(ruleCircumstances)
final ruleCircumstancesProvider = RuleCircumstancesProvider._();

final class RuleCircumstancesProvider
    extends
        $FunctionalProvider<
          RuleCircumstances,
          RuleCircumstances,
          RuleCircumstances
        >
    with $Provider<RuleCircumstances> {
  RuleCircumstancesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleCircumstancesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleCircumstancesHash();

  @$internal
  @override
  $ProviderElement<RuleCircumstances> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  RuleCircumstances create(Ref ref) {
    return ruleCircumstances(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RuleCircumstances value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RuleCircumstances>(value),
    );
  }
}

String _$ruleCircumstancesHash() => r'e1dd05ce0b706e480aae452e69cb6b91c1d2f103';
