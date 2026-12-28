// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_monitor_look_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(AppMonitorLookController)
final appMonitorLookControllerProvider = AppMonitorLookControllerProvider._();

final class AppMonitorLookControllerProvider
    extends $NotifierProvider<AppMonitorLookController, AppMonitorLook> {
  AppMonitorLookControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appMonitorLookControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appMonitorLookControllerHash();

  @$internal
  @override
  AppMonitorLookController create() => AppMonitorLookController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppMonitorLook value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppMonitorLook>(value),
    );
  }
}

String _$appMonitorLookControllerHash() =>
    r'e809e6fa9175be744781d66b92d2984a9e752606';

abstract class _$AppMonitorLookController extends $Notifier<AppMonitorLook> {
  AppMonitorLook build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppMonitorLook, AppMonitorLook>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppMonitorLook, AppMonitorLook>,
              AppMonitorLook,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
