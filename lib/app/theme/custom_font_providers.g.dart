// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'custom_font_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(customFontStore)
final customFontStoreProvider = CustomFontStoreProvider._();

final class CustomFontStoreProvider
    extends
        $FunctionalProvider<ChosenFileStore, ChosenFileStore, ChosenFileStore>
    with $Provider<ChosenFileStore> {
  CustomFontStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'customFontStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$customFontStoreHash();

  @$internal
  @override
  $ProviderElement<ChosenFileStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ChosenFileStore create(Ref ref) {
    return customFontStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ChosenFileStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ChosenFileStore>(value),
    );
  }
}

String _$customFontStoreHash() => r'6300dd401b5c4043285500670dafe31f41c15797';

/// Null for Inter. Awaited before the first frame, so the text does not
/// change face as the app opens.

@ProviderFor(CustomFontController)
final customFontControllerProvider = CustomFontControllerProvider._();

/// Null for Inter. Awaited before the first frame, so the text does not
/// change face as the app opens.
final class CustomFontControllerProvider
    extends $AsyncNotifierProvider<CustomFontController, CustomFont?> {
  /// Null for Inter. Awaited before the first frame, so the text does not
  /// change face as the app opens.
  CustomFontControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'customFontControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$customFontControllerHash();

  @$internal
  @override
  CustomFontController create() => CustomFontController();
}

String _$customFontControllerHash() =>
    r'22ead455760c171beda5df41d93994d07680734c';

/// Null for Inter. Awaited before the first frame, so the text does not
/// change face as the app opens.

abstract class _$CustomFontController extends $AsyncNotifier<CustomFont?> {
  FutureOr<CustomFont?> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<CustomFont?>, CustomFont?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<CustomFont?>, CustomFont?>,
              AsyncValue<CustomFont?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
