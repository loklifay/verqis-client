// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'icon_images_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The pictures chosen as icons, by digest. An unreadable document reads as
/// none, so the icons fall back to the default one.

@ProviderFor(IconImagesController)
final iconImagesControllerProvider = IconImagesControllerProvider._();

/// The pictures chosen as icons, by digest. An unreadable document reads as
/// none, so the icons fall back to the default one.
final class IconImagesControllerProvider
    extends
        $AsyncNotifierProvider<IconImagesController, Map<String, Uint8List>> {
  /// The pictures chosen as icons, by digest. An unreadable document reads as
  /// none, so the icons fall back to the default one.
  IconImagesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'iconImagesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$iconImagesControllerHash();

  @$internal
  @override
  IconImagesController create() => IconImagesController();
}

String _$iconImagesControllerHash() =>
    r'7d991b093b4c991e19e40e591c913a36b730b1aa';

/// The pictures chosen as icons, by digest. An unreadable document reads as
/// none, so the icons fall back to the default one.

abstract class _$IconImagesController
    extends $AsyncNotifier<Map<String, Uint8List>> {
  FutureOr<Map<String, Uint8List>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<AsyncValue<Map<String, Uint8List>>, Map<String, Uint8List>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<Map<String, Uint8List>>,
                Map<String, Uint8List>
              >,
              AsyncValue<Map<String, Uint8List>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
