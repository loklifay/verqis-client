// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'server_patches_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The machine's forwarding rules that are not ours, never touched.

@ProviderFor(foreignForwards)
final foreignForwardsProvider = ForeignForwardsFamily._();

/// The machine's forwarding rules that are not ours, never touched.

final class ForeignForwardsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ForeignForward>>,
          List<ForeignForward>,
          FutureOr<List<ForeignForward>>
        >
    with
        $FutureModifier<List<ForeignForward>>,
        $FutureProvider<List<ForeignForward>> {
  /// The machine's forwarding rules that are not ours, never touched.
  ForeignForwardsProvider._({
    required ForeignForwardsFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'foreignForwardsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$foreignForwardsHash();

  @override
  String toString() {
    return r'foreignForwardsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<ForeignForward>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<ForeignForward>> create(Ref ref) {
    final argument = this.argument as String;
    return foreignForwards(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ForeignForwardsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$foreignForwardsHash() => r'9907e21a1f4936ad03ab83fbe299b6e9e4657be5';

/// The machine's forwarding rules that are not ours, never touched.

final class ForeignForwardsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<ForeignForward>>, String> {
  ForeignForwardsFamily._()
    : super(
        retry: null,
        name: r'foreignForwardsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The machine's forwarding rules that are not ours, never touched.

  ForeignForwardsProvider call(String serverId) =>
      ForeignForwardsProvider._(argument: serverId, from: this);

  @override
  String toString() => r'foreignForwardsProvider';
}

/// The ports the devices holding a key took from the pool of [containerName].
/// Empty without SSH or a pool.

@ProviderFor(MapperLeases)
final mapperLeasesProvider = MapperLeasesFamily._();

/// The ports the devices holding a key took from the pool of [containerName].
/// Empty without SSH or a pool.
final class MapperLeasesProvider
    extends $AsyncNotifierProvider<MapperLeases, List<PortLease>> {
  /// The ports the devices holding a key took from the pool of [containerName].
  /// Empty without SSH or a pool.
  MapperLeasesProvider._({
    required MapperLeasesFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'mapperLeasesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mapperLeasesHash();

  @override
  String toString() {
    return r'mapperLeasesProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  MapperLeases create() => MapperLeases();

  @override
  bool operator ==(Object other) {
    return other is MapperLeasesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mapperLeasesHash() => r'04d8e78a6d86e5b16c820ab823ac263051714332';

/// The ports the devices holding a key took from the pool of [containerName].
/// Empty without SSH or a pool.

final class MapperLeasesFamily extends $Family
    with
        $ClassFamilyOverride<
          MapperLeases,
          AsyncValue<List<PortLease>>,
          List<PortLease>,
          FutureOr<List<PortLease>>,
          (String, String)
        > {
  MapperLeasesFamily._()
    : super(
        retry: null,
        name: r'mapperLeasesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The ports the devices holding a key took from the pool of [containerName].
  /// Empty without SSH or a pool.

  MapperLeasesProvider call(String serverId, String containerName) =>
      MapperLeasesProvider._(argument: (serverId, containerName), from: this);

  @override
  String toString() => r'mapperLeasesProvider';
}

/// The ports the devices holding a key took from the pool of [containerName].
/// Empty without SSH or a pool.

abstract class _$MapperLeases extends $AsyncNotifier<List<PortLease>> {
  late final _$args = ref.$arg as (String, String);
  String get serverId => _$args.$1;
  String get containerName => _$args.$2;

  FutureOr<List<PortLease>> build(String serverId, String containerName);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<List<PortLease>>, List<PortLease>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<PortLease>>, List<PortLease>>,
              AsyncValue<List<PortLease>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args.$1, _$args.$2));
  }
}

/// The record draws the list at once. The server probe wins on disagreement.

@ProviderFor(ServerPatchesController)
final serverPatchesControllerProvider = ServerPatchesControllerFamily._();

/// The record draws the list at once. The server probe wins on disagreement.
final class ServerPatchesControllerProvider
    extends
        $AsyncNotifierProvider<
          ServerPatchesController,
          List<ContainerPatchesView>
        > {
  /// The record draws the list at once. The server probe wins on disagreement.
  ServerPatchesControllerProvider._({
    required ServerPatchesControllerFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'serverPatchesControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$serverPatchesControllerHash();

  @override
  String toString() {
    return r'serverPatchesControllerProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  ServerPatchesController create() => ServerPatchesController();

  @override
  bool operator ==(Object other) {
    return other is ServerPatchesControllerProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$serverPatchesControllerHash() =>
    r'745c3499bf41505e0779bccbaa5301e5cfada9f9';

/// The record draws the list at once. The server probe wins on disagreement.

final class ServerPatchesControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          ServerPatchesController,
          AsyncValue<List<ContainerPatchesView>>,
          List<ContainerPatchesView>,
          FutureOr<List<ContainerPatchesView>>,
          String
        > {
  ServerPatchesControllerFamily._()
    : super(
        retry: null,
        name: r'serverPatchesControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The record draws the list at once. The server probe wins on disagreement.

  ServerPatchesControllerProvider call(String serverId) =>
      ServerPatchesControllerProvider._(argument: serverId, from: this);

  @override
  String toString() => r'serverPatchesControllerProvider';
}

/// The record draws the list at once. The server probe wins on disagreement.

abstract class _$ServerPatchesController
    extends $AsyncNotifier<List<ContainerPatchesView>> {
  late final _$args = ref.$arg as String;
  String get serverId => _$args;

  FutureOr<List<ContainerPatchesView>> build(String serverId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              AsyncValue<List<ContainerPatchesView>>,
              List<ContainerPatchesView>
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<List<ContainerPatchesView>>,
                List<ContainerPatchesView>
              >,
              AsyncValue<List<ContainerPatchesView>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
