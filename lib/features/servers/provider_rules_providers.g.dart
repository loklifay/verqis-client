// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'provider_rules_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The rule sets of the subscriptions and of the servers keys came from, keyed
/// by [RuleSetOwner.key]. Nothing a provider or an owner sends acts before the
/// person accepts that version. The servers document marks which sets are on.

@ProviderFor(ProviderRulesController)
final providerRulesControllerProvider = ProviderRulesControllerProvider._();

/// The rule sets of the subscriptions and of the servers keys came from, keyed
/// by [RuleSetOwner.key]. Nothing a provider or an owner sends acts before the
/// person accepts that version. The servers document marks which sets are on.
final class ProviderRulesControllerProvider
    extends $AsyncNotifierProvider<ProviderRulesController, ProviderRules> {
  /// The rule sets of the subscriptions and of the servers keys came from, keyed
  /// by [RuleSetOwner.key]. Nothing a provider or an owner sends acts before the
  /// person accepts that version. The servers document marks which sets are on.
  ProviderRulesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'providerRulesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$providerRulesControllerHash();

  @$internal
  @override
  ProviderRulesController create() => ProviderRulesController();
}

String _$providerRulesControllerHash() =>
    r'a09a4745adfa26398333846b5593b235b7b0ff89';

/// The rule sets of the subscriptions and of the servers keys came from, keyed
/// by [RuleSetOwner.key]. Nothing a provider or an owner sends acts before the
/// person accepts that version. The servers document marks which sets are on.

abstract class _$ProviderRulesController extends $AsyncNotifier<ProviderRules> {
  FutureOr<ProviderRules> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<ProviderRules>, ProviderRules>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<ProviderRules>, ProviderRules>,
              AsyncValue<ProviderRules>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The rules a session on [serverId] is under, as [ruleSetsOfSession]
/// answers. A store that failed to open counts as unreadable.

@ProviderFor(ruleSetsOfServer)
final ruleSetsOfServerProvider = RuleSetsOfServerFamily._();

/// The rules a session on [serverId] is under, as [ruleSetsOfSession]
/// answers. A store that failed to open counts as unreadable.

final class RuleSetsOfServerProvider
    extends
        $FunctionalProvider<
          Result<List<TrafficRule>>,
          Result<List<TrafficRule>>,
          Result<List<TrafficRule>>
        >
    with $Provider<Result<List<TrafficRule>>> {
  /// The rules a session on [serverId] is under, as [ruleSetsOfSession]
  /// answers. A store that failed to open counts as unreadable.
  RuleSetsOfServerProvider._({
    required RuleSetsOfServerFamily super.from,
    required String? super.argument,
  }) : super(
         retry: null,
         name: r'ruleSetsOfServerProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$ruleSetsOfServerHash();

  @override
  String toString() {
    return r'ruleSetsOfServerProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<Result<List<TrafficRule>>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Result<List<TrafficRule>> create(Ref ref) {
    final argument = this.argument as String?;
    return ruleSetsOfServer(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Result<List<TrafficRule>> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Result<List<TrafficRule>>>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is RuleSetsOfServerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$ruleSetsOfServerHash() => r'582f3d6a57c9da848806c710d6cffd2189463fc4';

/// The rules a session on [serverId] is under, as [ruleSetsOfSession]
/// answers. A store that failed to open counts as unreadable.

final class RuleSetsOfServerFamily extends $Family
    with $FunctionalFamilyOverride<Result<List<TrafficRule>>, String?> {
  RuleSetsOfServerFamily._()
    : super(
        retry: null,
        name: r'ruleSetsOfServerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// The rules a session on [serverId] is under, as [ruleSetsOfSession]
  /// answers. A store that failed to open counts as unreadable.

  RuleSetsOfServerProvider call(String? serverId) =>
      RuleSetsOfServerProvider._(argument: serverId, from: this);

  @override
  String toString() => r'ruleSetsOfServerProvider';
}
