// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'theme_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(sharedPreferences)
final sharedPreferencesProvider = SharedPreferencesProvider._();

final class SharedPreferencesProvider
    extends
        $FunctionalProvider<
          SharedPreferencesWithCache,
          SharedPreferencesWithCache,
          SharedPreferencesWithCache
        >
    with $Provider<SharedPreferencesWithCache> {
  SharedPreferencesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sharedPreferencesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sharedPreferencesHash();

  @$internal
  @override
  $ProviderElement<SharedPreferencesWithCache> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  SharedPreferencesWithCache create(Ref ref) {
    return sharedPreferences(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SharedPreferencesWithCache value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SharedPreferencesWithCache>(value),
    );
  }
}

String _$sharedPreferencesHash() => r'2b36a1d982bacdd47296b7337030022b269df9c2';

@ProviderFor(ThemeModeController)
final themeModeControllerProvider = ThemeModeControllerProvider._();

final class ThemeModeControllerProvider
    extends $NotifierProvider<ThemeModeController, ThemeMode> {
  ThemeModeControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'themeModeControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$themeModeControllerHash();

  @$internal
  @override
  ThemeModeController create() => ThemeModeController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ThemeMode value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ThemeMode>(value),
    );
  }
}

String _$themeModeControllerHash() =>
    r'3aa4b9c9d697a31979dbab879bfa59125f2fc530';

abstract class _$ThemeModeController extends $Notifier<ThemeMode> {
  ThemeMode build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ThemeMode, ThemeMode>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ThemeMode, ThemeMode>,
              ThemeMode,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Percent of the free room, negative upwards. Integers, since `0.01` slider
/// steps overshoot the maximum and trip the slider's assertion.

@ProviderFor(ConnectButtonOffsetController)
final connectButtonOffsetControllerProvider =
    ConnectButtonOffsetControllerProvider._();

/// Percent of the free room, negative upwards. Integers, since `0.01` slider
/// steps overshoot the maximum and trip the slider's assertion.
final class ConnectButtonOffsetControllerProvider
    extends $NotifierProvider<ConnectButtonOffsetController, int> {
  /// Percent of the free room, negative upwards. Integers, since `0.01` slider
  /// steps overshoot the maximum and trip the slider's assertion.
  ConnectButtonOffsetControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectButtonOffsetControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectButtonOffsetControllerHash();

  @$internal
  @override
  ConnectButtonOffsetController create() => ConnectButtonOffsetController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$connectButtonOffsetControllerHash() =>
    r'c6a71a3df5bc55f4995c60f62cb6b2772add366d';

/// Percent of the free room, negative upwards. Integers, since `0.01` slider
/// steps overshoot the maximum and trip the slider's assertion.

abstract class _$ConnectButtonOffsetController extends $Notifier<int> {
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

/// Off by default: the row is for whoever wants the home screen to say it.

@ProviderFor(HomeFeaturesShownController)
final homeFeaturesShownControllerProvider =
    HomeFeaturesShownControllerProvider._();

/// Off by default: the row is for whoever wants the home screen to say it.
final class HomeFeaturesShownControllerProvider
    extends $NotifierProvider<HomeFeaturesShownController, bool> {
  /// Off by default: the row is for whoever wants the home screen to say it.
  HomeFeaturesShownControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'homeFeaturesShownControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$homeFeaturesShownControllerHash();

  @$internal
  @override
  HomeFeaturesShownController create() => HomeFeaturesShownController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$homeFeaturesShownControllerHash() =>
    r'a8da11a146ac3d1efb130fb693c75e8c73db6df7';

/// Off by default: the row is for whoever wants the home screen to say it.

abstract class _$HomeFeaturesShownController extends $Notifier<bool> {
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

/// The offset while the tunnel is up, unset it follows the idle one.

@ProviderFor(ConnectedButtonOffsetController)
final connectedButtonOffsetControllerProvider =
    ConnectedButtonOffsetControllerProvider._();

/// The offset while the tunnel is up, unset it follows the idle one.
final class ConnectedButtonOffsetControllerProvider
    extends $NotifierProvider<ConnectedButtonOffsetController, int> {
  /// The offset while the tunnel is up, unset it follows the idle one.
  ConnectedButtonOffsetControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'connectedButtonOffsetControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$connectedButtonOffsetControllerHash();

  @$internal
  @override
  ConnectedButtonOffsetController create() => ConnectedButtonOffsetController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$connectedButtonOffsetControllerHash() =>
    r'0c97b09e8bb0a0d216179c22086322b33a26c345';

/// The offset while the tunnel is up, unset it follows the idle one.

abstract class _$ConnectedButtonOffsetController extends $Notifier<int> {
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

/// The optional places of the navigation panel, home and settings are
/// always there.

@ProviderFor(NavigationTabsController)
final navigationTabsControllerProvider = NavigationTabsControllerProvider._();

/// The optional places of the navigation panel, home and settings are
/// always there.
final class NavigationTabsControllerProvider
    extends $NotifierProvider<NavigationTabsController, PanelPlaces> {
  /// The optional places of the navigation panel, home and settings are
  /// always there.
  NavigationTabsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'navigationTabsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$navigationTabsControllerHash();

  @$internal
  @override
  NavigationTabsController create() => NavigationTabsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PanelPlaces value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PanelPlaces>(value),
    );
  }
}

String _$navigationTabsControllerHash() =>
    r'5958836794a134f3ac7b8e343519272065d14443';

/// The optional places of the navigation panel, home and settings are
/// always there.

abstract class _$NavigationTabsController extends $Notifier<PanelPlaces> {
  PanelPlaces build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PanelPlaces, PanelPlaces>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PanelPlaces, PanelPlaces>,
              PanelPlaces,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Only matters in a window wide enough for the full panel.

@ProviderFor(SidebarCollapsedController)
final sidebarCollapsedControllerProvider =
    SidebarCollapsedControllerProvider._();

/// Only matters in a window wide enough for the full panel.
final class SidebarCollapsedControllerProvider
    extends $NotifierProvider<SidebarCollapsedController, bool> {
  /// Only matters in a window wide enough for the full panel.
  SidebarCollapsedControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sidebarCollapsedControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sidebarCollapsedControllerHash();

  @$internal
  @override
  SidebarCollapsedController create() => SidebarCollapsedController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sidebarCollapsedControllerHash() =>
    r'2104aa3b2b30e002244003167b6b1b5a83e5a65c';

/// Only matters in a window wide enough for the full panel.

abstract class _$SidebarCollapsedController extends $Notifier<bool> {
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

/// The start list's percent of the room two paired lists share. One for every
/// screen, so the lists stand alike wherever they appear.

@ProviderFor(PairedListsSplitController)
final pairedListsSplitControllerProvider =
    PairedListsSplitControllerProvider._();

/// The start list's percent of the room two paired lists share. One for every
/// screen, so the lists stand alike wherever they appear.
final class PairedListsSplitControllerProvider
    extends $NotifierProvider<PairedListsSplitController, int> {
  /// The start list's percent of the room two paired lists share. One for every
  /// screen, so the lists stand alike wherever they appear.
  PairedListsSplitControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'pairedListsSplitControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$pairedListsSplitControllerHash();

  @$internal
  @override
  PairedListsSplitController create() => PairedListsSplitController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$pairedListsSplitControllerHash() =>
    r'3ba1a1d5ac40e0debb9fdd1616fed009b366ca47';

/// The start list's percent of the room two paired lists share. One for every
/// screen, so the lists stand alike wherever they appear.

abstract class _$PairedListsSplitController extends $Notifier<int> {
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

/// Logical pixels of the list that stands beside the screens it opens: the
/// list keeps its width as the window grows.

@ProviderFor(PaneListWidthController)
final paneListWidthControllerProvider = PaneListWidthControllerProvider._();

/// Logical pixels of the list that stands beside the screens it opens: the
/// list keeps its width as the window grows.
final class PaneListWidthControllerProvider
    extends $NotifierProvider<PaneListWidthController, int> {
  /// Logical pixels of the list that stands beside the screens it opens: the
  /// list keeps its width as the window grows.
  PaneListWidthControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'paneListWidthControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$paneListWidthControllerHash();

  @$internal
  @override
  PaneListWidthController create() => PaneListWidthController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$paneListWidthControllerHash() =>
    r'54789b4cf108ac36ff6bed988fce3cbe29ce29c1';

/// Logical pixels of the list that stands beside the screens it opens: the
/// list keeps its width as the window grows.

abstract class _$PaneListWidthController extends $Notifier<int> {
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

@ProviderFor(PanelFrameController)
final panelFrameControllerProvider = PanelFrameControllerProvider._();

final class PanelFrameControllerProvider
    extends $NotifierProvider<PanelFrameController, PanelFrame> {
  PanelFrameControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'panelFrameControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$panelFrameControllerHash();

  @$internal
  @override
  PanelFrameController create() => PanelFrameController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PanelFrame value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PanelFrame>(value),
    );
  }
}

String _$panelFrameControllerHash() =>
    r'd6ff5b816159186ba13ca7068d18ec60d8a201aa';

abstract class _$PanelFrameController extends $Notifier<PanelFrame> {
  PanelFrame build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<PanelFrame, PanelFrame>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<PanelFrame, PanelFrame>,
              PanelFrame,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// One setting for the in-app mark, the launcher and the window icon. The
/// setting is the record: the Android alias does not survive a reinstall, and
/// the Windows icon lives only as long as the window.

@ProviderFor(AppMarkController)
final appMarkControllerProvider = AppMarkControllerProvider._();

/// One setting for the in-app mark, the launcher and the window icon. The
/// setting is the record: the Android alias does not survive a reinstall, and
/// the Windows icon lives only as long as the window.
final class AppMarkControllerProvider
    extends $NotifierProvider<AppMarkController, AppMarkSettings> {
  /// One setting for the in-app mark, the launcher and the window icon. The
  /// setting is the record: the Android alias does not survive a reinstall, and
  /// the Windows icon lives only as long as the window.
  AppMarkControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appMarkControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appMarkControllerHash();

  @$internal
  @override
  AppMarkController create() => AppMarkController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppMarkSettings value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppMarkSettings>(value),
    );
  }
}

String _$appMarkControllerHash() => r'db5557fd51195464117214bde0e27f4bb8d9e2fe';

/// One setting for the in-app mark, the launcher and the window icon. The
/// setting is the record: the Android alias does not survive a reinstall, and
/// the Windows icon lives only as long as the window.

abstract class _$AppMarkController extends $Notifier<AppMarkSettings> {
  AppMarkSettings build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppMarkSettings, AppMarkSettings>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppMarkSettings, AppMarkSettings>,
              AppMarkSettings,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The theme each brightness wears: a [BuiltInTheme] by name or a
/// [CustomTheme] by id.

@ProviderFor(ThemeSlotController)
final themeSlotControllerProvider = ThemeSlotControllerFamily._();

/// The theme each brightness wears: a [BuiltInTheme] by name or a
/// [CustomTheme] by id.
final class ThemeSlotControllerProvider
    extends $NotifierProvider<ThemeSlotController, String> {
  /// The theme each brightness wears: a [BuiltInTheme] by name or a
  /// [CustomTheme] by id.
  ThemeSlotControllerProvider._({
    required ThemeSlotControllerFamily super.from,
    required ui.Brightness super.argument,
  }) : super(
         retry: null,
         name: r'themeSlotControllerProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$themeSlotControllerHash();

  @override
  String toString() {
    return r'themeSlotControllerProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  ThemeSlotController create() => ThemeSlotController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ThemeSlotControllerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$themeSlotControllerHash() =>
    r'c1d288585c593c9f88d1e1c7780a8a28c7a7bd30';

/// The theme each brightness wears: a [BuiltInTheme] by name or a
/// [CustomTheme] by id.

final class ThemeSlotControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          ThemeSlotController,
          String,
          String,
          String,
          ui.Brightness
        > {
  ThemeSlotControllerFamily._()
    : super(
        retry: null,
        name: r'themeSlotControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// The theme each brightness wears: a [BuiltInTheme] by name or a
  /// [CustomTheme] by id.

  ThemeSlotControllerProvider call(ui.Brightness slot) =>
      ThemeSlotControllerProvider._(argument: slot, from: this);

  @override
  String toString() => r'themeSlotControllerProvider';
}

/// The theme each brightness wears: a [BuiltInTheme] by name or a
/// [CustomTheme] by id.

abstract class _$ThemeSlotController extends $Notifier<String> {
  late final _$args = ref.$arg as ui.Brightness;
  ui.Brightness get slot => _$args;

  String build(ui.Brightness slot);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String, String>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String, String>,
              String,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

@ProviderFor(CustomThemesController)
final customThemesControllerProvider = CustomThemesControllerProvider._();

final class CustomThemesControllerProvider
    extends $NotifierProvider<CustomThemesController, List<CustomTheme>> {
  CustomThemesControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'customThemesControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$customThemesControllerHash();

  @$internal
  @override
  CustomThemesController create() => CustomThemesController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<CustomTheme> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<CustomTheme>>(value),
    );
  }
}

String _$customThemesControllerHash() =>
    r'3df0b4eb813e266460be9cc1c11f0231f4ee362c';

abstract class _$CustomThemesController extends $Notifier<List<CustomTheme>> {
  List<CustomTheme> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<CustomTheme>, List<CustomTheme>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<CustomTheme>, List<CustomTheme>>,
              List<CustomTheme>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(themePalette)
final themePaletteProvider = ThemePaletteFamily._();

final class ThemePaletteProvider
    extends $FunctionalProvider<AppColors, AppColors, AppColors>
    with $Provider<AppColors> {
  ThemePaletteProvider._({
    required ThemePaletteFamily super.from,
    required ui.Brightness super.argument,
  }) : super(
         retry: null,
         name: r'themePaletteProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$themePaletteHash();

  @override
  String toString() {
    return r'themePaletteProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<AppColors> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AppColors create(Ref ref) {
    final argument = this.argument as ui.Brightness;
    return themePalette(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppColors value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppColors>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ThemePaletteProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$themePaletteHash() => r'86bed3d84ff936820d5afeaf88540d83efcff0c1';

final class ThemePaletteFamily extends $Family
    with $FunctionalFamilyOverride<AppColors, ui.Brightness> {
  ThemePaletteFamily._()
    : super(
        retry: null,
        name: r'themePaletteProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  ThemePaletteProvider call(ui.Brightness slot) =>
      ThemePaletteProvider._(argument: slot, from: this);

  @override
  String toString() => r'themePaletteProvider';
}

/// The accent of the theme a brightness wears: the shared one on a built-in,
/// the theme's own on a custom one, where the theme keeps the result.

@ProviderFor(SlotAccentController)
final slotAccentControllerProvider = SlotAccentControllerFamily._();

/// The accent of the theme a brightness wears: the shared one on a built-in,
/// the theme's own on a custom one, where the theme keeps the result.
final class SlotAccentControllerProvider
    extends $NotifierProvider<SlotAccentController, AccentSettings> {
  /// The accent of the theme a brightness wears: the shared one on a built-in,
  /// the theme's own on a custom one, where the theme keeps the result.
  SlotAccentControllerProvider._({
    required SlotAccentControllerFamily super.from,
    required ui.Brightness super.argument,
  }) : super(
         retry: null,
         name: r'slotAccentControllerProvider',
         isAutoDispose: false,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$slotAccentControllerHash();

  @override
  String toString() {
    return r'slotAccentControllerProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  SlotAccentController create() => SlotAccentController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AccentSettings value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AccentSettings>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is SlotAccentControllerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$slotAccentControllerHash() =>
    r'06a544114b90a1511cbf9835f67e0f841f781c0d';

/// The accent of the theme a brightness wears: the shared one on a built-in,
/// the theme's own on a custom one, where the theme keeps the result.

final class SlotAccentControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          SlotAccentController,
          AccentSettings,
          AccentSettings,
          AccentSettings,
          ui.Brightness
        > {
  SlotAccentControllerFamily._()
    : super(
        retry: null,
        name: r'slotAccentControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );

  /// The accent of the theme a brightness wears: the shared one on a built-in,
  /// the theme's own on a custom one, where the theme keeps the result.

  SlotAccentControllerProvider call(ui.Brightness slot) =>
      SlotAccentControllerProvider._(argument: slot, from: this);

  @override
  String toString() => r'slotAccentControllerProvider';
}

/// The accent of the theme a brightness wears: the shared one on a built-in,
/// the theme's own on a custom one, where the theme keeps the result.

abstract class _$SlotAccentController extends $Notifier<AccentSettings> {
  late final _$args = ref.$arg as ui.Brightness;
  ui.Brightness get slot => _$args;

  AccentSettings build(ui.Brightness slot);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AccentSettings, AccentSettings>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AccentSettings, AccentSettings>,
              AccentSettings,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}

@ProviderFor(AccentController)
final accentControllerProvider = AccentControllerProvider._();

final class AccentControllerProvider
    extends $NotifierProvider<AccentController, AccentSettings> {
  AccentControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'accentControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$accentControllerHash();

  @$internal
  @override
  AccentController create() => AccentController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AccentSettings value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AccentSettings>(value),
    );
  }
}

String _$accentControllerHash() => r'0d6aa94ae93fdd6602a2437a2821c5516abb94d6';

abstract class _$AccentController extends $Notifier<AccentSettings> {
  AccentSettings build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AccentSettings, AccentSettings>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AccentSettings, AccentSettings>,
              AccentSettings,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
