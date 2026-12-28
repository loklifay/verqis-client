// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'rule_list_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ruleListStore)
final ruleListStoreProvider = RuleListStoreProvider._();

final class RuleListStoreProvider
    extends $FunctionalProvider<RuleListStore, RuleListStore, RuleListStore>
    with $Provider<RuleListStore> {
  RuleListStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleListStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleListStoreHash();

  @$internal
  @override
  $ProviderElement<RuleListStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  RuleListStore create(Ref ref) {
    return ruleListStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RuleListStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RuleListStore>(value),
    );
  }
}

String _$ruleListStoreHash() => r'd34afeb0eefd0215e6219ef5699db77bddd281eb';

@ProviderFor(ruleListReader)
final ruleListReaderProvider = RuleListReaderProvider._();

final class RuleListReaderProvider
    extends $FunctionalProvider<RuleListReader, RuleListReader, RuleListReader>
    with $Provider<RuleListReader> {
  RuleListReaderProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleListReaderProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleListReaderHash();

  @$internal
  @override
  $ProviderElement<RuleListReader> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  RuleListReader create(Ref ref) {
    return ruleListReader(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RuleListReader value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RuleListReader>(value),
    );
  }
}

String _$ruleListReaderHash() => r'8bb6ae4c84de0ce3d101a781ab2ce49692712916';

/// Null where the engines read this device's own directory. Lists go over as
/// the provider tables do, so wherever those go.

@ProviderFor(serviceRuleLists)
final serviceRuleListsProvider = ServiceRuleListsProvider._();

/// Null where the engines read this device's own directory. Lists go over as
/// the provider tables do, so wherever those go.

final class ServiceRuleListsProvider
    extends
        $FunctionalProvider<
          ServiceRuleLists?,
          ServiceRuleLists?,
          ServiceRuleLists?
        >
    with $Provider<ServiceRuleLists?> {
  /// Null where the engines read this device's own directory. Lists go over as
  /// the provider tables do, so wherever those go.
  ServiceRuleListsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceRuleListsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceRuleListsHash();

  @$internal
  @override
  $ProviderElement<ServiceRuleLists?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ServiceRuleLists? create(Ref ref) {
    return serviceRuleLists(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServiceRuleLists? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServiceRuleLists?>(value),
    );
  }
}

String _$serviceRuleListsHash() => r'58e07b98f8f60380ead436be43184b10d932bb07';

/// Asked again on every change of the service's state. Unknown reads as yes,
/// which refuses nothing here and leaves an older service to refuse the start.

@ProviderFor(serviceKeepsRuleLists)
final serviceKeepsRuleListsProvider = ServiceKeepsRuleListsProvider._();

/// Asked again on every change of the service's state. Unknown reads as yes,
/// which refuses nothing here and leaves an older service to refuse the start.

final class ServiceKeepsRuleListsProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, FutureOr<bool>>
    with $FutureModifier<bool>, $FutureProvider<bool> {
  /// Asked again on every change of the service's state. Unknown reads as yes,
  /// which refuses nothing here and leaves an older service to refuse the start.
  ServiceKeepsRuleListsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceKeepsRuleListsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceKeepsRuleListsHash();

  @$internal
  @override
  $FutureProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<bool> create(Ref ref) {
    return serviceKeepsRuleLists(ref);
  }
}

String _$serviceKeepsRuleListsHash() =>
    r'd27bb0979f9c1dea0e755d2ea90323234d0058b8';

/// What the standard policy, every profile, every draft and the updates held
/// back name. Null while one of them is unread, when no file is known unowned.

@ProviderFor(ruleListsStored)
final ruleListsStoredProvider = RuleListsStoredProvider._();

/// What the standard policy, every profile, every draft and the updates held
/// back name. Null while one of them is unread, when no file is known unowned.

final class RuleListsStoredProvider
    extends
        $FunctionalProvider<
          AsyncValue<Set<RuleListReference>?>,
          Set<RuleListReference>?,
          FutureOr<Set<RuleListReference>?>
        >
    with
        $FutureModifier<Set<RuleListReference>?>,
        $FutureProvider<Set<RuleListReference>?> {
  /// What the standard policy, every profile, every draft and the updates held
  /// back name. Null while one of them is unread, when no file is known unowned.
  RuleListsStoredProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleListsStoredProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleListsStoredHash();

  @$internal
  @override
  $FutureProviderElement<Set<RuleListReference>?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Set<RuleListReference>?> create(Ref ref) {
    return ruleListsStored(ref);
  }
}

String _$ruleListsStoredHash() => r'69a5b8b96042e0bbb77b63832213a2ae624e8458';

/// The list files: each is written before a policy names it, stays while a
/// stored policy or the running session does, and reaches the desktop service
/// before a session that reads it.

@ProviderFor(RuleListFiles)
final ruleListFilesProvider = RuleListFilesProvider._();

/// The list files: each is written before a policy names it, stays while a
/// stored policy or the running session does, and reaches the desktop service
/// before a session that reads it.
final class RuleListFilesProvider
    extends $NotifierProvider<RuleListFiles, void> {
  /// The list files: each is written before a policy names it, stays while a
  /// stored policy or the running session does, and reaches the desktop service
  /// before a session that reads it.
  RuleListFilesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleListFilesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleListFilesHash();

  @$internal
  @override
  RuleListFiles create() => RuleListFiles();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$ruleListFilesHash() => r'f72d6c1364ee73fcd2d732b6ec1ffeb3fa6aee12';

/// The list files: each is written before a policy names it, stays while a
/// stored policy or the running session does, and reaches the desktop service
/// before a session that reads it.

abstract class _$RuleListFiles extends $Notifier<void> {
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

/// Kept while watched, so a screen asking about names reads each file once.

@ProviderFor(ruleListIndex)
final ruleListIndexProvider = RuleListIndexFamily._();

/// Kept while watched, so a screen asking about names reads each file once.

final class RuleListIndexProvider
    extends
        $FunctionalProvider<
          AsyncValue<RuleListIndex?>,
          RuleListIndex?,
          FutureOr<RuleListIndex?>
        >
    with $FutureModifier<RuleListIndex?>, $FutureProvider<RuleListIndex?> {
  /// Kept while watched, so a screen asking about names reads each file once.
  RuleListIndexProvider._({
    required RuleListIndexFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'ruleListIndexProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$ruleListIndexHash();

  @override
  String toString() {
    return r'ruleListIndexProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<RuleListIndex?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<RuleListIndex?> create(Ref ref) {
    final argument = this.argument as String;
    return ruleListIndex(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is RuleListIndexProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$ruleListIndexHash() => r'0f499f73bbfc7508ad06dfc354a3a49637fe75a6';

/// Kept while watched, so a screen asking about names reads each file once.

final class RuleListIndexFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<RuleListIndex?>, String> {
  RuleListIndexFamily._()
    : super(
        retry: null,
        name: r'ruleListIndexProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Kept while watched, so a screen asking about names reads each file once.

  RuleListIndexProvider call(String digest) =>
      RuleListIndexProvider._(argument: digest, from: this);

  @override
  String toString() => r'ruleListIndexProvider';
}

/// What a session on any profile asks the lists and categories for the names
/// with a resolver of their own. Answers at once where there is nothing to read.

@ProviderFor(resolverSets)
final resolverSetsProvider = ResolverSetsProvider._();

/// What a session on any profile asks the lists and categories for the names
/// with a resolver of their own. Answers at once where there is nothing to read.

final class ResolverSetsProvider
    extends
        $FunctionalProvider<AsyncValue<RuleSets>, RuleSets, FutureOr<RuleSets>>
    with $FutureModifier<RuleSets>, $FutureProvider<RuleSets> {
  /// What a session on any profile asks the lists and categories for the names
  /// with a resolver of their own. Answers at once where there is nothing to read.
  ResolverSetsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resolverSetsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resolverSetsHash();

  @$internal
  @override
  $FutureProviderElement<RuleSets> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<RuleSets> create(Ref ref) {
    return resolverSets(ref);
  }
}

String _$resolverSetsHash() => r'a2cc920d183d938071546ab1ffa6ee8d3295f682';

/// Runs on another isolate, which a widget test cannot wait for.

@ProviderFor(ruleListSearch)
final ruleListSearchProvider = RuleListSearchProvider._();

/// Runs on another isolate, which a widget test cannot wait for.

final class RuleListSearchProvider
    extends $FunctionalProvider<RuleListSearch, RuleListSearch, RuleListSearch>
    with $Provider<RuleListSearch> {
  /// Runs on another isolate, which a widget test cannot wait for.
  RuleListSearchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleListSearchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleListSearchHash();

  @$internal
  @override
  $ProviderElement<RuleListSearch> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  RuleListSearch create(Ref ref) {
    return ruleListSearch(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RuleListSearch value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RuleListSearch>(value),
    );
  }
}

String _$ruleListSearchHash() => r'8c2dc40b2a0b3cf818bb026754eeb05e7055c510';

/// The lists of the policy as far as they are loaded, rebuilt as each arrives.

@ProviderFor(ruleListLookup)
final ruleListLookupProvider = RuleListLookupProvider._();

/// The lists of the policy as far as they are loaded, rebuilt as each arrives.

final class RuleListLookupProvider
    extends $FunctionalProvider<RuleListLookup, RuleListLookup, RuleListLookup>
    with $Provider<RuleListLookup> {
  /// The lists of the policy as far as they are loaded, rebuilt as each arrives.
  RuleListLookupProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ruleListLookupProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ruleListLookupHash();

  @$internal
  @override
  $ProviderElement<RuleListLookup> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  RuleListLookup create(Ref ref) {
    return ruleListLookup(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RuleListLookup value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RuleListLookup>(value),
    );
  }
}

String _$ruleListLookupHash() => r'9ab29adacb60415707dce2a168b14083f100e41b';
