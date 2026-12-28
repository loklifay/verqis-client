// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'entrance_port_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null while nothing ran. Keeps the last event afterwards, for the container
/// it names.

@ProviderFor(EntrancePortController)
final entrancePortControllerProvider = EntrancePortControllerProvider._();

/// Null while nothing ran. Keeps the last event afterwards, for the container
/// it names.
final class EntrancePortControllerProvider
    extends
        $NotifierProvider<
          EntrancePortController,
          ({String containerName, MigrationProgress progress})?
        > {
  /// Null while nothing ran. Keeps the last event afterwards, for the container
  /// it names.
  EntrancePortControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'entrancePortControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$entrancePortControllerHash();

  @$internal
  @override
  EntrancePortController create() => EntrancePortController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(
    ({String containerName, MigrationProgress progress})? value,
  ) {
    return $ProviderOverride(
      origin: this,
      providerOverride:
          $SyncValueProvider<
            ({String containerName, MigrationProgress progress})?
          >(value),
    );
  }
}

String _$entrancePortControllerHash() =>
    r'b20e255d71ac3129f6b1af49d0f7f6a14714981a';

/// Null while nothing ran. Keeps the last event afterwards, for the container
/// it names.

abstract class _$EntrancePortController
    extends $Notifier<({String containerName, MigrationProgress progress})?> {
  ({String containerName, MigrationProgress progress})? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<
              ({String containerName, MigrationProgress progress})?,
              ({String containerName, MigrationProgress progress})?
            >;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                ({String containerName, MigrationProgress progress})?,
                ({String containerName, MigrationProgress progress})?
              >,
              ({String containerName, MigrationProgress progress})?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
