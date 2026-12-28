// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'switch_style_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(SwitchStyleController)
final switchStyleControllerProvider = SwitchStyleControllerProvider._();

final class SwitchStyleControllerProvider
    extends $NotifierProvider<SwitchStyleController, SwitchStyle> {
  SwitchStyleControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'switchStyleControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$switchStyleControllerHash();

  @$internal
  @override
  SwitchStyleController create() => SwitchStyleController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SwitchStyle value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SwitchStyle>(value),
    );
  }
}

String _$switchStyleControllerHash() =>
    r'fb84167484f10c68e26c55544813b9ba1ec1671c';

abstract class _$SwitchStyleController extends $Notifier<SwitchStyle> {
  SwitchStyle build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SwitchStyle, SwitchStyle>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SwitchStyle, SwitchStyle>,
              SwitchStyle,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
