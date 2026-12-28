// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'migrate_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// How a move installs.

@ProviderFor(serverMover)
final serverMoverProvider = ServerMoverProvider._();

/// How a move installs.

final class ServerMoverProvider
    extends $FunctionalProvider<MoverOf, MoverOf, MoverOf>
    with $Provider<MoverOf> {
  /// How a move installs.
  ServerMoverProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serverMoverProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serverMoverHash();

  @$internal
  @override
  $ProviderElement<MoverOf> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  MoverOf create(Ref ref) {
    return serverMover(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MoverOf value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MoverOf>(value),
    );
  }
}

String _$serverMoverHash() => r'f49a13b5649ec15bf90224c179e93d09a289fb92';

/// Null while nothing is running. Keeps the last event afterwards.

@ProviderFor(MigrateController)
final migrateControllerProvider = MigrateControllerProvider._();

/// Null while nothing is running. Keeps the last event afterwards.
final class MigrateControllerProvider
    extends $NotifierProvider<MigrateController, MigrationProgress?> {
  /// Null while nothing is running. Keeps the last event afterwards.
  MigrateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'migrateControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$migrateControllerHash();

  @$internal
  @override
  MigrateController create() => MigrateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MigrationProgress? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MigrationProgress?>(value),
    );
  }
}

String _$migrateControllerHash() => r'782571cc86dd5bf4109ea9dd10e9f3daf7b50561';

/// Null while nothing is running. Keeps the last event afterwards.

abstract class _$MigrateController extends $Notifier<MigrationProgress?> {
  MigrationProgress? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<MigrationProgress?, MigrationProgress?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<MigrationProgress?, MigrationProgress?>,
              MigrationProgress?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
