// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'toast_queue.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ToastQueue)
final toastQueueProvider = ToastQueueProvider._();

final class ToastQueueProvider
    extends $NotifierProvider<ToastQueue, ToastQueueState> {
  ToastQueueProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'toastQueueProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$toastQueueHash();

  @$internal
  @override
  ToastQueue create() => ToastQueue();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ToastQueueState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ToastQueueState>(value),
    );
  }
}

String _$toastQueueHash() => r'517a5186186351c91da1c5e20806ef407511224a';

abstract class _$ToastQueue extends $Notifier<ToastQueueState> {
  ToastQueueState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ToastQueueState, ToastQueueState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ToastQueueState, ToastQueueState>,
              ToastQueueState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
