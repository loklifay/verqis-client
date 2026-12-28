// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'field_style_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(FieldStyleController)
final fieldStyleControllerProvider = FieldStyleControllerProvider._();

final class FieldStyleControllerProvider
    extends $NotifierProvider<FieldStyleController, FieldStyle> {
  FieldStyleControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'fieldStyleControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$fieldStyleControllerHash();

  @$internal
  @override
  FieldStyleController create() => FieldStyleController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FieldStyle value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FieldStyle>(value),
    );
  }
}

String _$fieldStyleControllerHash() =>
    r'6d36d119ad844e9b4c2ee590c560fce68d810a51';

abstract class _$FieldStyleController extends $Notifier<FieldStyle> {
  FieldStyle build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<FieldStyle, FieldStyle>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<FieldStyle, FieldStyle>,
              FieldStyle,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
