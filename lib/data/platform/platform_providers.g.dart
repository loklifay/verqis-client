// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'platform_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Overridden in `main`, where the command line is.

@ProviderFor(launchLink)
final launchLinkProvider = LaunchLinkProvider._();

/// Overridden in `main`, where the command line is.

final class LaunchLinkProvider
    extends $FunctionalProvider<String?, String?, String?>
    with $Provider<String?> {
  /// Overridden in `main`, where the command line is.
  LaunchLinkProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'launchLinkProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$launchLinkHash();

  @$internal
  @override
  $ProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String? create(Ref ref) {
    return launchLink(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$launchLinkHash() => r'df87d3c2b5fe263927e9ef2ae9a022e61c79bf61';

/// Overridden in `main` on the desktop: deciding by `Platform` alone would put
/// a live service client and its timer into every widget test on Windows.

@ProviderFor(importChannel)
final importChannelProvider = ImportChannelProvider._();

/// Overridden in `main` on the desktop: deciding by `Platform` alone would put
/// a live service client and its timer into every widget test on Windows.

final class ImportChannelProvider
    extends $FunctionalProvider<ImportChannel, ImportChannel, ImportChannel>
    with $Provider<ImportChannel> {
  /// Overridden in `main` on the desktop: deciding by `Platform` alone would put
  /// a live service client and its timer into every widget test on Windows.
  ImportChannelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'importChannelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$importChannelHash();

  @$internal
  @override
  $ProviderElement<ImportChannel> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ImportChannel create(Ref ref) {
    return importChannel(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ImportChannel value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ImportChannel>(value),
    );
  }
}

String _$importChannelHash() => r'e5cbf3d7cd90dedbd68ce1027b95248a5c5a786f';

@ProviderFor(installForeground)
final installForegroundProvider = InstallForegroundProvider._();

final class InstallForegroundProvider
    extends
        $FunctionalProvider<
          InstallForeground,
          InstallForeground,
          InstallForeground
        >
    with $Provider<InstallForeground> {
  InstallForegroundProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'installForegroundProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$installForegroundHash();

  @$internal
  @override
  $ProviderElement<InstallForeground> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  InstallForeground create(Ref ref) {
    return installForeground(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InstallForeground value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InstallForeground>(value),
    );
  }
}

String _$installForegroundHash() => r'4317b9070116c46b00319d6674f31cc004a0702d';

@ProviderFor(systemChannel)
final systemChannelProvider = SystemChannelProvider._();

final class SystemChannelProvider
    extends $FunctionalProvider<SystemChannel, SystemChannel, SystemChannel>
    with $Provider<SystemChannel> {
  SystemChannelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'systemChannelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$systemChannelHash();

  @$internal
  @override
  $ProviderElement<SystemChannel> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SystemChannel create(Ref ref) {
    return systemChannel(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SystemChannel value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SystemChannel>(value),
    );
  }
}

String _$systemChannelHash() => r'23cb9f91d79623ba38e1b8bee22be730c06b0c60';

/// Listened to only while something moves for it. A stream that fails is
/// taken as no saving, as is silence.

@ProviderFor(powerSaving)
final powerSavingProvider = PowerSavingProvider._();

/// Listened to only while something moves for it. A stream that fails is
/// taken as no saving, as is silence.

final class PowerSavingProvider
    extends $FunctionalProvider<AsyncValue<bool>, bool, Stream<bool>>
    with $FutureModifier<bool>, $StreamProvider<bool> {
  /// Listened to only while something moves for it. A stream that fails is
  /// taken as no saving, as is silence.
  PowerSavingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'powerSavingProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$powerSavingHash();

  @$internal
  @override
  $StreamProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $StreamProviderElement(pointer);

  @override
  Stream<bool> create(Ref ref) {
    return powerSaving(ref);
  }
}

String _$powerSavingHash() => r'b9a6523f3690430e0d7d9d51c35b3e187d2c6329';

/// Loaded before the first frame: a TV screen takes focus when first built.

@ProviderFor(DeviceTraitsController)
final deviceTraitsControllerProvider = DeviceTraitsControllerProvider._();

/// Loaded before the first frame: a TV screen takes focus when first built.
final class DeviceTraitsControllerProvider
    extends $NotifierProvider<DeviceTraitsController, DeviceTraits> {
  /// Loaded before the first frame: a TV screen takes focus when first built.
  DeviceTraitsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'deviceTraitsControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$deviceTraitsControllerHash();

  @$internal
  @override
  DeviceTraitsController create() => DeviceTraitsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DeviceTraits value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DeviceTraits>(value),
    );
  }
}

String _$deviceTraitsControllerHash() =>
    r'87d374f8e5721bbd49a59a9449615101e36e720f';

/// Loaded before the first frame: a TV screen takes focus when first built.

abstract class _$DeviceTraitsController extends $Notifier<DeviceTraits> {
  DeviceTraits build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<DeviceTraits, DeviceTraits>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<DeviceTraits, DeviceTraits>,
              DeviceTraits,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Overridden in `main` on the desktop, as [importChannel] is.

@ProviderFor(globalHotkeyChannel)
final globalHotkeyChannelProvider = GlobalHotkeyChannelProvider._();

/// Overridden in `main` on the desktop, as [importChannel] is.

final class GlobalHotkeyChannelProvider
    extends
        $FunctionalProvider<
          GlobalHotkeyChannel,
          GlobalHotkeyChannel,
          GlobalHotkeyChannel
        >
    with $Provider<GlobalHotkeyChannel> {
  /// Overridden in `main` on the desktop, as [importChannel] is.
  GlobalHotkeyChannelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'globalHotkeyChannelProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$globalHotkeyChannelHash();

  @$internal
  @override
  $ProviderElement<GlobalHotkeyChannel> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  GlobalHotkeyChannel create(Ref ref) {
    return globalHotkeyChannel(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(GlobalHotkeyChannel value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<GlobalHotkeyChannel>(value),
    );
  }
}

String _$globalHotkeyChannelHash() =>
    r'db999e44ca916fd7b215aa99e85625fbe1a63cdd';

/// Not gated by platform: it answers null off Windows, and tests draw it on
/// any host.

@ProviderFor(windowIcon)
final windowIconProvider = WindowIconProvider._();

/// Not gated by platform: it answers null off Windows, and tests draw it on
/// any host.

final class WindowIconProvider
    extends $FunctionalProvider<WindowIcon, WindowIcon, WindowIcon>
    with $Provider<WindowIcon> {
  /// Not gated by platform: it answers null off Windows, and tests draw it on
  /// any host.
  WindowIconProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'windowIconProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$windowIconHash();

  @$internal
  @override
  $ProviderElement<WindowIcon> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  WindowIcon create(Ref ref) {
    return windowIcon(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(WindowIcon value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<WindowIcon>(value),
    );
  }
}

String _$windowIconHash() => r'5965d6b328b85bfa584c70a1346f57d655ae0606';

@ProviderFor(brightScreen)
final brightScreenProvider = BrightScreenProvider._();

final class BrightScreenProvider
    extends $FunctionalProvider<BrightScreen, BrightScreen, BrightScreen>
    with $Provider<BrightScreen> {
  BrightScreenProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'brightScreenProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$brightScreenHash();

  @$internal
  @override
  $ProviderElement<BrightScreen> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  BrightScreen create(Ref ref) {
    return brightScreen(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BrightScreen value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BrightScreen>(value),
    );
  }
}

String _$brightScreenHash() => r'15f845e65e39cfba2cf40873983abad9bfd81656';

@ProviderFor(qrScanner)
final qrScannerProvider = QrScannerProvider._();

final class QrScannerProvider
    extends $FunctionalProvider<QrScanner, QrScanner, QrScanner>
    with $Provider<QrScanner> {
  QrScannerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'qrScannerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$qrScannerHash();

  @$internal
  @override
  $ProviderElement<QrScanner> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  QrScanner create(Ref ref) {
    return qrScanner(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(QrScanner value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<QrScanner>(value),
    );
  }
}

String _$qrScannerHash() => r'96d90c0ad1fec550c08b4f4808318d933f512a43';
