// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'settings_tiles_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The tiles pinned over the settings' groups, in the order they stand.

@ProviderFor(SettingsTilesController)
final settingsTilesControllerProvider = SettingsTilesControllerProvider._();

/// The tiles pinned over the settings' groups, in the order they stand.
final class SettingsTilesControllerProvider
    extends $NotifierProvider<SettingsTilesController, List<SettingsTile>> {
  /// The tiles pinned over the settings' groups, in the order they stand.
  SettingsTilesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'settingsTilesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$settingsTilesControllerHash();

  @$internal
  @override
  SettingsTilesController create() => SettingsTilesController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<SettingsTile> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<SettingsTile>>(value),
    );
  }
}

String _$settingsTilesControllerHash() =>
    r'6fac0b6c940b5429fd25c1d2698703234518d012';

/// The tiles pinned over the settings' groups, in the order they stand.

abstract class _$SettingsTilesController extends $Notifier<List<SettingsTile>> {
  List<SettingsTile> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<SettingsTile>, List<SettingsTile>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<SettingsTile>, List<SettingsTile>>,
              List<SettingsTile>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
