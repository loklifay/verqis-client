// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'multihop_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The entries whose chain the last rotation of an exit could not be carried
/// over to: they dial a set that no longer exists. Kept until seen.

@ProviderFor(ChainsLeftBehind)
final chainsLeftBehindProvider = ChainsLeftBehindProvider._();

/// The entries whose chain the last rotation of an exit could not be carried
/// over to: they dial a set that no longer exists. Kept until seen.
final class ChainsLeftBehindProvider
    extends $NotifierProvider<ChainsLeftBehind, List<String>> {
  /// The entries whose chain the last rotation of an exit could not be carried
  /// over to: they dial a set that no longer exists. Kept until seen.
  ChainsLeftBehindProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chainsLeftBehindProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$chainsLeftBehindHash();

  @$internal
  @override
  ChainsLeftBehind create() => ChainsLeftBehind();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$chainsLeftBehindHash() => r'859876cb785010242b9fd312abea5f5e016d26a5';

/// The entries whose chain the last rotation of an exit could not be carried
/// over to: they dial a set that no longer exists. Kept until seen.

abstract class _$ChainsLeftBehind extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Never cached across screens: the answer rests on two servers.

@ProviderFor(MultihopController)
final multihopControllerProvider = MultihopControllerFamily._();

/// Never cached across screens: the answer rests on two servers.
final class MultihopControllerProvider
    extends $AsyncNotifierProvider<MultihopController, MultihopView> {
  /// Never cached across screens: the answer rests on two servers.
  MultihopControllerProvider._({
    required MultihopControllerFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'multihopControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$multihopControllerHash();

  @override
  String toString() {
    return r'multihopControllerProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  MultihopController create() => MultihopController();

  @override
  bool operator ==(Object other) {
    return other is MultihopControllerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$multihopControllerHash() =>
    r'e41e025093116ca3ef14c7e0eb3135ce112d0456';

/// Never cached across screens: the answer rests on two servers.

final class MultihopControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          MultihopController,
          AsyncValue<MultihopView>,
          MultihopView,
          FutureOr<MultihopView>,
          (String, String)
        > {
  MultihopControllerFamily._()
    : super(
        retry: null,
        name: r'multihopControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Never cached across screens: the answer rests on two servers.

  MultihopControllerProvider call(String serverId, String containerName) =>
      MultihopControllerProvider._(
        argument: (serverId, containerName),
        from: this,
      );

  @override
  String toString() => r'multihopControllerProvider';
}

/// Never cached across screens: the answer rests on two servers.

abstract class _$MultihopController extends $AsyncNotifier<MultihopView> {
  late final _$args = ref.$arg as (String, String);
  String get serverId => _$args.$1;
  String get containerName => _$args.$2;

  FutureOr<MultihopView> build(String serverId, String containerName);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<MultihopView>, MultihopView>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<MultihopView>, MultihopView>,
              AsyncValue<MultihopView>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}
