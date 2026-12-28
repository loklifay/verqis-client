// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'hotkey_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// One document for all actions, so «no combination» stays apart from
/// «nothing was ever said».

@ProviderFor(HotkeysController)
final hotkeysControllerProvider = HotkeysControllerProvider._();

/// One document for all actions, so «no combination» stays apart from
/// «nothing was ever said».
final class HotkeysControllerProvider
    extends $NotifierProvider<HotkeysController, Map<HotkeyAction, Hotkey?>> {
  /// One document for all actions, so «no combination» stays apart from
  /// «nothing was ever said».
  HotkeysControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'hotkeysControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$hotkeysControllerHash();

  @$internal
  @override
  HotkeysController create() => HotkeysController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<HotkeyAction, Hotkey?> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<HotkeyAction, Hotkey?>>(value),
    );
  }
}

String _$hotkeysControllerHash() => r'68ea4dfdfad8e384b6960666b936316f4bb2ed86';

/// One document for all actions, so «no combination» stays apart from
/// «nothing was ever said».

abstract class _$HotkeysController
    extends $Notifier<Map<HotkeyAction, Hotkey?>> {
  Map<HotkeyAction, Hotkey?> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<Map<HotkeyAction, Hotkey?>, Map<HotkeyAction, Hotkey?>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                Map<HotkeyAction, Hotkey?>,
                Map<HotkeyAction, Hotkey?>
              >,
              Map<HotkeyAction, Hotkey?>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// None by default: a registration takes the combination away from every
/// other application on the machine.

@ProviderFor(GlobalHotkeyController)
final globalHotkeyControllerProvider = GlobalHotkeyControllerProvider._();

/// None by default: a registration takes the combination away from every
/// other application on the machine.
final class GlobalHotkeyControllerProvider
    extends $NotifierProvider<GlobalHotkeyController, Hotkey?> {
  /// None by default: a registration takes the combination away from every
  /// other application on the machine.
  GlobalHotkeyControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'globalHotkeyControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$globalHotkeyControllerHash();

  @$internal
  @override
  GlobalHotkeyController create() => GlobalHotkeyController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Hotkey? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Hotkey?>(value),
    );
  }
}

String _$globalHotkeyControllerHash() =>
    r'd06923f64067a60dca9ccd7b0bce32d611dd05c0';

/// None by default: a registration takes the combination away from every
/// other application on the machine.

abstract class _$GlobalHotkeyController extends $Notifier<Hotkey?> {
  Hotkey? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Hotkey?, Hotkey?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Hotkey?, Hotkey?>,
              Hotkey?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
