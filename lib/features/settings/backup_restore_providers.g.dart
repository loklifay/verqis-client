// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'backup_restore_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept alive past the screen that asks: what a restore wrote is always read
/// again.

@ProviderFor(BackupRestore)
final backupRestoreProvider = BackupRestoreProvider._();

/// Kept alive past the screen that asks: what a restore wrote is always read
/// again.
final class BackupRestoreProvider
    extends $NotifierProvider<BackupRestore, void> {
  /// Kept alive past the screen that asks: what a restore wrote is always read
  /// again.
  BackupRestoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupRestoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupRestoreHash();

  @$internal
  @override
  BackupRestore create() => BackupRestore();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$backupRestoreHash() => r'0d14b6f9cb84b9eb09e0ed029581d52dc08900a0';

/// Kept alive past the screen that asks: what a restore wrote is always read
/// again.

abstract class _$BackupRestore extends $Notifier<void> {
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
