// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'settings_search_request.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The accelerator is pressed above the navigator, often before the field
/// exists, so it leaves a request.

@ProviderFor(SettingsSearchRequest)
final settingsSearchRequestProvider = SettingsSearchRequestProvider._();

/// The accelerator is pressed above the navigator, often before the field
/// exists, so it leaves a request.
final class SettingsSearchRequestProvider
    extends $NotifierProvider<SettingsSearchRequest, bool> {
  /// The accelerator is pressed above the navigator, often before the field
  /// exists, so it leaves a request.
  SettingsSearchRequestProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'settingsSearchRequestProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$settingsSearchRequestHash();

  @$internal
  @override
  SettingsSearchRequest create() => SettingsSearchRequest();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$settingsSearchRequestHash() =>
    r'2b9aa70c645bc007ddccce80e92f83bb26135f53';

/// The accelerator is pressed above the navigator, often before the field
/// exists, so it leaves a request.

abstract class _$SettingsSearchRequest extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
