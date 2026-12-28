// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'modal_look_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ModalLookController)
final modalLookControllerProvider = ModalLookControllerProvider._();

final class ModalLookControllerProvider
    extends $NotifierProvider<ModalLookController, ModalLook> {
  ModalLookControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'modalLookControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$modalLookControllerHash();

  @$internal
  @override
  ModalLookController create() => ModalLookController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ModalLook value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ModalLook>(value),
    );
  }
}

String _$modalLookControllerHash() =>
    r'f657e1601799ff3c91db0a96336719c22766934e';

abstract class _$ModalLookController extends $Notifier<ModalLook> {
  ModalLook build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ModalLook, ModalLook>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ModalLook, ModalLook>,
              ModalLook,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
