// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'service_draft.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Kept alive: nothing listens between the screen that fills it and the one
/// that reads it.

@ProviderFor(ServiceDraftController)
final serviceDraftControllerProvider = ServiceDraftControllerProvider._();

/// Kept alive: nothing listens between the screen that fills it and the one
/// that reads it.
final class ServiceDraftControllerProvider
    extends $NotifierProvider<ServiceDraftController, ServiceDraft?> {
  /// Kept alive: nothing listens between the screen that fills it and the one
  /// that reads it.
  ServiceDraftControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'serviceDraftControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$serviceDraftControllerHash();

  @$internal
  @override
  ServiceDraftController create() => ServiceDraftController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ServiceDraft? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ServiceDraft?>(value),
    );
  }
}

String _$serviceDraftControllerHash() =>
    r'e387528d6393da00e063519ad07caf1ee22c45eb';

/// Kept alive: nothing listens between the screen that fills it and the one
/// that reads it.

abstract class _$ServiceDraftController extends $Notifier<ServiceDraft?> {
  ServiceDraft? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ServiceDraft?, ServiceDraft?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ServiceDraft?, ServiceDraft?>,
              ServiceDraft?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
