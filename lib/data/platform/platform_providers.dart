import 'dart:io';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';

import '../desktop/window_icon.dart';
import '../install/install_foreground.dart';
import 'bright_screen.dart';
import 'global_hotkey_channel.dart';
import 'import_channel.dart';
import 'qr_scanner.dart';
import 'system_channel.dart';

part 'platform_providers.g.dart';

const AppLogger _logger = AppLogger('platform');

/// Overridden in `main`, where the command line is.
@Riverpod(keepAlive: true)
String? launchLink(Ref ref) => null;

/// Overridden in `main` on the desktop: deciding by `Platform` alone would put
/// a live service client and its timer into every widget test on Windows.
@Riverpod(keepAlive: true)
ImportChannel importChannel(Ref ref) =>
    Platform.isAndroid ? AndroidImportChannel() : const NoImportChannel();

@Riverpod(keepAlive: true)
InstallForeground installForeground(Ref ref) => Platform.isAndroid
    ? AndroidInstallForeground()
    : const NoInstallForeground();

@Riverpod(keepAlive: true)
SystemChannel systemChannel(Ref ref) => switch (Platform.operatingSystem) {
  'android' => AndroidSystemChannel(),
  'windows' => WindowsSystemChannel(),
  'linux' => LinuxSystemChannel(),
  _ => const UnsupportedSystemChannel(),
};

/// Listened to only while something moves for it. A stream that fails is
/// taken as no saving, as is silence.
@riverpod
Stream<bool> powerSaving(Ref ref) => ref
    .watch(systemChannelProvider)
    .powerSaving()
    .handleError((Object error, StackTrace stackTrace) {
      _logger.warning('Power saving is unknown', error, stackTrace);
    });

/// Loaded before the first frame: a TV screen takes focus when first built.
@Riverpod(keepAlive: true)
class DeviceTraitsController extends _$DeviceTraitsController {
  @override
  DeviceTraits build() => DeviceTraits.assumed;

  Future<void> load() async {
    try {
      state = await ref.read(systemChannelProvider).deviceTraits();
    } on PlatformFailure catch (error, stackTrace) {
      _logger.warning('Device traits are unknown', error, stackTrace);
    }
  }
}

/// Overridden in `main` on the desktop, as [importChannel] is.
@Riverpod(keepAlive: true)
GlobalHotkeyChannel globalHotkeyChannel(Ref ref) =>
    const NoGlobalHotkeyChannel();

/// Not gated by platform: it answers null off Windows, and tests draw it on
/// any host.
@Riverpod(keepAlive: true)
WindowIcon windowIcon(Ref ref) => const WindowIcon();

@Riverpod(keepAlive: true)
BrightScreen brightScreen(Ref ref) =>
    BrightScreen(ref.watch(systemChannelProvider));

@Riverpod(keepAlive: true)
QrScanner qrScanner(Ref ref) {
  if (!Platform.isAndroid && !Platform.isIOS) return const NoQrScanner();
  final scanner = CameraQrScanner();
  ref.onDispose(scanner.dispose);
  return scanner;
}
