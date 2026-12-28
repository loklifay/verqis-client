// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'settings_tiles_skin_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(SettingsTilesSkinController)
final settingsTilesSkinControllerProvider =
    SettingsTilesSkinControllerProvider._();

final class SettingsTilesSkinControllerProvider
    extends $NotifierProvider<SettingsTilesSkinController, SettingsTilesSkin> {
  SettingsTilesSkinControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'settingsTilesSkinControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$settingsTilesSkinControllerHash();

  @$internal
  @override
  SettingsTilesSkinController create() => SettingsTilesSkinController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SettingsTilesSkin value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SettingsTilesSkin>(value),
    );
  }
}

String _$settingsTilesSkinControllerHash() =>
    r'd602e0be202bf862c51c0aec57410aed96df6b07';

abstract class _$SettingsTilesSkinController
    extends $Notifier<SettingsTilesSkin> {
  SettingsTilesSkin build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SettingsTilesSkin, SettingsTilesSkin>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SettingsTilesSkin, SettingsTilesSkin>,
              SettingsTilesSkin,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
