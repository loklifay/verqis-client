// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'wallpaper_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(wallpaperStore)
final wallpaperStoreProvider = WallpaperStoreProvider._();

final class WallpaperStoreProvider
    extends
        $FunctionalProvider<ChosenFileStore, ChosenFileStore, ChosenFileStore>
    with $Provider<ChosenFileStore> {
  WallpaperStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'wallpaperStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$wallpaperStoreHash();

  @$internal
  @override
  $ProviderElement<ChosenFileStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ChosenFileStore create(Ref ref) {
    return wallpaperStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ChosenFileStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ChosenFileStore>(value),
    );
  }
}

String _$wallpaperStoreHash() => r'bcea0087c3c70eb7b293dae9fe6f3ee3247542d6';

/// The picture behind the main screen, null for none. Awaited before the
/// first frame, so the screen does not open bare and fill a moment later.

@ProviderFor(WallpaperController)
final wallpaperControllerProvider = WallpaperControllerProvider._();

/// The picture behind the main screen, null for none. Awaited before the
/// first frame, so the screen does not open bare and fill a moment later.
final class WallpaperControllerProvider
    extends $AsyncNotifierProvider<WallpaperController, Uint8List?> {
  /// The picture behind the main screen, null for none. Awaited before the
  /// first frame, so the screen does not open bare and fill a moment later.
  WallpaperControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'wallpaperControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$wallpaperControllerHash();

  @$internal
  @override
  WallpaperController create() => WallpaperController();
}

String _$wallpaperControllerHash() =>
    r'fc71cffad9791fd6aa87bf7648d9d0b105a00639';

/// The picture behind the main screen, null for none. Awaited before the
/// first frame, so the screen does not open bare and fill a moment later.

abstract class _$WallpaperController extends $AsyncNotifier<Uint8List?> {
  FutureOr<Uint8List?> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<Uint8List?>, Uint8List?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<Uint8List?>, Uint8List?>,
              AsyncValue<Uint8List?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Percent of the theme's background laid over the picture. The floor keeps
/// the text readable whatever the picture.

@ProviderFor(WallpaperFadeController)
final wallpaperFadeControllerProvider = WallpaperFadeControllerProvider._();

/// Percent of the theme's background laid over the picture. The floor keeps
/// the text readable whatever the picture.
final class WallpaperFadeControllerProvider
    extends $NotifierProvider<WallpaperFadeController, int> {
  /// Percent of the theme's background laid over the picture. The floor keeps
  /// the text readable whatever the picture.
  WallpaperFadeControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'wallpaperFadeControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$wallpaperFadeControllerHash();

  @$internal
  @override
  WallpaperFadeController create() => WallpaperFadeController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$wallpaperFadeControllerHash() =>
    r'2c1a782e5dcb34f71d037518d8fdd5e856e602d6';

/// Percent of the theme's background laid over the picture. The floor keeps
/// the text readable whatever the picture.

abstract class _$WallpaperFadeController extends $Notifier<int> {
  int build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int, int>,
              int,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(WallpaperBlurController)
final wallpaperBlurControllerProvider = WallpaperBlurControllerProvider._();

final class WallpaperBlurControllerProvider
    extends $NotifierProvider<WallpaperBlurController, bool> {
  WallpaperBlurControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'wallpaperBlurControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$wallpaperBlurControllerHash();

  @$internal
  @override
  WallpaperBlurController create() => WallpaperBlurController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$wallpaperBlurControllerHash() =>
    r'0d60e005ec85de86ebdc241440cb01b5c0773ae0';

abstract class _$WallpaperBlurController extends $Notifier<bool> {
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

@ProviderFor(WallpaperFocusController)
final wallpaperFocusControllerProvider = WallpaperFocusControllerProvider._();

final class WallpaperFocusControllerProvider
    extends $NotifierProvider<WallpaperFocusController, WallpaperFocus> {
  WallpaperFocusControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'wallpaperFocusControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$wallpaperFocusControllerHash();

  @$internal
  @override
  WallpaperFocusController create() => WallpaperFocusController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WallpaperFocus value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WallpaperFocus>(value),
    );
  }
}

String _$wallpaperFocusControllerHash() =>
    r'53c08c7f6c766bf086ca1664d5d026b92f4bbed0';

abstract class _$WallpaperFocusController extends $Notifier<WallpaperFocus> {
  WallpaperFocus build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<WallpaperFocus, WallpaperFocus>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<WallpaperFocus, WallpaperFocus>,
              WallpaperFocus,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Before kinds, a stored picture was the wallpaper.

@ProviderFor(WallpaperKindController)
final wallpaperKindControllerProvider = WallpaperKindControllerProvider._();

/// Before kinds, a stored picture was the wallpaper.
final class WallpaperKindControllerProvider
    extends $NotifierProvider<WallpaperKindController, WallpaperKind> {
  /// Before kinds, a stored picture was the wallpaper.
  WallpaperKindControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'wallpaperKindControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$wallpaperKindControllerHash();

  @$internal
  @override
  WallpaperKindController create() => WallpaperKindController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WallpaperKind value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WallpaperKind>(value),
    );
  }
}

String _$wallpaperKindControllerHash() =>
    r'74bbca6b0f6d3e808414511e094dfaeeaba82940';

/// Before kinds, a stored picture was the wallpaper.

abstract class _$WallpaperKindController extends $Notifier<WallpaperKind> {
  WallpaperKind build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<WallpaperKind, WallpaperKind>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<WallpaperKind, WallpaperKind>,
              WallpaperKind,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(BlobToneController)
final blobToneControllerProvider = BlobToneControllerProvider._();

final class BlobToneControllerProvider
    extends $NotifierProvider<BlobToneController, BlobTone> {
  BlobToneControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'blobToneControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$blobToneControllerHash();

  @$internal
  @override
  BlobToneController create() => BlobToneController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BlobTone value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BlobTone>(value),
    );
  }
}

String _$blobToneControllerHash() =>
    r'd481ea83fdbd88892da4b55ddc77592ffd1333e0';

abstract class _$BlobToneController extends $Notifier<BlobTone> {
  BlobTone build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<BlobTone, BlobTone>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<BlobTone, BlobTone>,
              BlobTone,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Which of the blob layouts is drawn, the first is the one shown until a
/// pattern is chosen.

@ProviderFor(BlobPatternController)
final blobPatternControllerProvider = BlobPatternControllerProvider._();

/// Which of the blob layouts is drawn, the first is the one shown until a
/// pattern is chosen.
final class BlobPatternControllerProvider
    extends $NotifierProvider<BlobPatternController, int> {
  /// Which of the blob layouts is drawn, the first is the one shown until a
  /// pattern is chosen.
  BlobPatternControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'blobPatternControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$blobPatternControllerHash();

  @$internal
  @override
  BlobPatternController create() => BlobPatternController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$blobPatternControllerHash() =>
    r'5256cb8771d9203b123aae0a5b069ff29077b3de';

/// Which of the blob layouts is drawn, the first is the one shown until a
/// pattern is chosen.

abstract class _$BlobPatternController extends $Notifier<int> {
  int build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int, int>,
              int,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(BlobsMovingController)
final blobsMovingControllerProvider = BlobsMovingControllerProvider._();

final class BlobsMovingControllerProvider
    extends $NotifierProvider<BlobsMovingController, bool> {
  BlobsMovingControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'blobsMovingControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$blobsMovingControllerHash();

  @$internal
  @override
  BlobsMovingController create() => BlobsMovingController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$blobsMovingControllerHash() =>
    r'9bf57d069862c6ba9ac45a7efc39a7587bc907f2';

abstract class _$BlobsMovingController extends $Notifier<bool> {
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

/// A new installation's haze is the live one.

@ProviderFor(HazeLookController)
final hazeLookControllerProvider = HazeLookControllerProvider._();

/// A new installation's haze is the live one.
final class HazeLookControllerProvider
    extends $NotifierProvider<HazeLookController, HazeLook> {
  /// A new installation's haze is the live one.
  HazeLookControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'hazeLookControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$hazeLookControllerHash();

  @$internal
  @override
  HazeLookController create() => HazeLookController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(HazeLook value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<HazeLook>(value),
    );
  }
}

String _$hazeLookControllerHash() =>
    r'2ee68854d018e9e10e795d4915d5e1295a95feb7';

/// A new installation's haze is the live one.

abstract class _$HazeLookController extends $Notifier<HazeLook> {
  HazeLook build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<HazeLook, HazeLook>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<HazeLook, HazeLook>,
              HazeLook,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Null where the device's renderer refuses the shader, the haze then
/// drifts as blobs.

@ProviderFor(hazeProgram)
final hazeProgramProvider = HazeProgramProvider._();

/// Null where the device's renderer refuses the shader, the haze then
/// drifts as blobs.

final class HazeProgramProvider
    extends
        $FunctionalProvider<
          AsyncValue<ui.FragmentProgram?>,
          ui.FragmentProgram?,
          FutureOr<ui.FragmentProgram?>
        >
    with
        $FutureModifier<ui.FragmentProgram?>,
        $FutureProvider<ui.FragmentProgram?> {
  /// Null where the device's renderer refuses the shader, the haze then
  /// drifts as blobs.
  HazeProgramProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'hazeProgramProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$hazeProgramHash();

  @$internal
  @override
  $FutureProviderElement<ui.FragmentProgram?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ui.FragmentProgram?> create(Ref ref) {
    return hazeProgram(ref);
  }
}

String _$hazeProgramHash() => r'32c624a0e3a8cb03dafbd077922012568b286910';

/// When the tunnel last came up or went down, for the haze to flare at it.

@ProviderFor(BackdropFlashController)
final backdropFlashControllerProvider = BackdropFlashControllerProvider._();

/// When the tunnel last came up or went down, for the haze to flare at it.
final class BackdropFlashControllerProvider
    extends $NotifierProvider<BackdropFlashController, DateTime?> {
  /// When the tunnel last came up or went down, for the haze to flare at it.
  BackdropFlashControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backdropFlashControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backdropFlashControllerHash();

  @$internal
  @override
  BackdropFlashController create() => BackdropFlashController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime?>(value),
    );
  }
}

String _$backdropFlashControllerHash() =>
    r'5f948fbeec927078c7670e7a4192ed2a1057eda6';

/// When the tunnel last came up or went down, for the haze to flare at it.

abstract class _$BackdropFlashController extends $Notifier<DateTime?> {
  DateTime? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DateTime?, DateTime?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DateTime?, DateTime?>,
              DateTime?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// One clock for the moving backdrop of every screen, so a route opens on the
/// haze where it stands rather than from its start.

@ProviderFor(backdropClock)
final backdropClockProvider = BackdropClockProvider._();

/// One clock for the moving backdrop of every screen, so a route opens on the
/// haze where it stands rather than from its start.

final class BackdropClockProvider
    extends $FunctionalProvider<BackdropClock, BackdropClock, BackdropClock>
    with $Provider<BackdropClock> {
  /// One clock for the moving backdrop of every screen, so a route opens on the
  /// haze where it stands rather than from its start.
  BackdropClockProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backdropClockProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backdropClockHash();

  @$internal
  @override
  $ProviderElement<BackdropClock> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  BackdropClock create(Ref ref) {
    return backdropClock(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BackdropClock value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BackdropClock>(value),
    );
  }
}

String _$backdropClockHash() => r'6bda81b32223e1ab7b2d42ce70e227e398445836';

/// The picture behind the screens, null unless it is the chosen kind.

@ProviderFor(shownWallpaper)
final shownWallpaperProvider = ShownWallpaperProvider._();

/// The picture behind the screens, null unless it is the chosen kind.

final class ShownWallpaperProvider
    extends $FunctionalProvider<Uint8List?, Uint8List?, Uint8List?>
    with $Provider<Uint8List?> {
  /// The picture behind the screens, null unless it is the chosen kind.
  ShownWallpaperProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'shownWallpaperProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$shownWallpaperHash();

  @$internal
  @override
  $ProviderElement<Uint8List?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  Uint8List? create(Ref ref) {
    return shownWallpaper(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Uint8List? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Uint8List?>(value),
    );
  }
}

String _$shownWallpaperHash() => r'2d2db0d95baf90913147f07540a41d5e347c8d49';
