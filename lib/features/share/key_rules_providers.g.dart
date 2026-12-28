// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'key_rules_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept in the container record so the condition is typed once per server.
/// Local state, stripped on export. The issued config carries its own copy.

@ProviderFor(IssuedRulesController)
final issuedRulesControllerProvider = IssuedRulesControllerFamily._();

/// Kept in the container record so the condition is typed once per server.
/// Local state, stripped on export. The issued config carries its own copy.
final class IssuedRulesControllerProvider
    extends $NotifierProvider<IssuedRulesController, KeyBoundRules> {
  /// Kept in the container record so the condition is typed once per server.
  /// Local state, stripped on export. The issued config carries its own copy.
  IssuedRulesControllerProvider._({
    required IssuedRulesControllerFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'issuedRulesControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$issuedRulesControllerHash();

  @override
  String toString() {
    return r'issuedRulesControllerProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  IssuedRulesController create() => IssuedRulesController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(KeyBoundRules value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<KeyBoundRules>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is IssuedRulesControllerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$issuedRulesControllerHash() =>
    r'3ea7bdf858e596816a3d57d7be41a5f63d13da74';

/// Kept in the container record so the condition is typed once per server.
/// Local state, stripped on export. The issued config carries its own copy.

final class IssuedRulesControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          IssuedRulesController,
          KeyBoundRules,
          KeyBoundRules,
          KeyBoundRules,
          (String, String)
        > {
  IssuedRulesControllerFamily._()
    : super(
        retry: null,
        name: r'issuedRulesControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Kept in the container record so the condition is typed once per server.
  /// Local state, stripped on export. The issued config carries its own copy.

  IssuedRulesControllerProvider call(String serverId, String containerName) =>
      IssuedRulesControllerProvider._(
        argument: (serverId, containerName),
        from: this,
      );

  @override
  String toString() => r'issuedRulesControllerProvider';
}

/// Kept in the container record so the condition is typed once per server.
/// Local state, stripped on export. The issued config carries its own copy.

abstract class _$IssuedRulesController extends $Notifier<KeyBoundRules> {
  late final _$args = ref.$arg as (String, String);
  String get serverId => _$args.$1;
  String get containerName => _$args.$2;

  KeyBoundRules build(String serverId, String containerName);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<KeyBoundRules, KeyBoundRules>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<KeyBoundRules, KeyBoundRules>,
              KeyBoundRules,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}
