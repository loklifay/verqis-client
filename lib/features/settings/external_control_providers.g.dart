// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'external_control_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Off by default. The secret survives turning the feature off and on, so
/// scripts written against it keep working.

@ProviderFor(ExternalControlController)
final externalControlControllerProvider = ExternalControlControllerProvider._();

/// Off by default. The secret survives turning the feature off and on, so
/// scripts written against it keep working.
final class ExternalControlControllerProvider
    extends
        $NotifierProvider<ExternalControlController, ExternalControlSettings> {
  /// Off by default. The secret survives turning the feature off and on, so
  /// scripts written against it keep working.
  ExternalControlControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'externalControlControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$externalControlControllerHash();

  @$internal
  @override
  ExternalControlController create() => ExternalControlController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ExternalControlSettings value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ExternalControlSettings>(value),
    );
  }
}

String _$externalControlControllerHash() =>
    r'84c1973f04075970021e28e92ed4dc13b5f064b8';

/// Off by default. The secret survives turning the feature off and on, so
/// scripts written against it keep working.

abstract class _$ExternalControlController
    extends $Notifier<ExternalControlSettings> {
  ExternalControlSettings build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<ExternalControlSettings, ExternalControlSettings>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ExternalControlSettings, ExternalControlSettings>,
              ExternalControlSettings,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
