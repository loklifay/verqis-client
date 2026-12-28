import 'dart:io';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../data/config/json_read.dart';
import '../../data/desktop/desktop_tray.dart';
import '../../data/desktop/desktop_window.dart';
import '../../data/desktop/elevation.dart';
import '../../data/desktop/executable_version.dart';
import '../../data/desktop/linux_autostart.dart';
import '../../data/desktop/renderer_choice.dart';
import '../../data/desktop/renderer_loss.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/desktop/windows_autostart.dart';
import '../theme/theme_providers.dart';
import 'desktop_shell.dart';
import 'tray_clicks.dart';
import 'window_geometry.dart';
import '../../data/settings/preference_writes.dart';

part 'desktop_providers.g.dart';

const String _closeToTrayKey = 'desktop.closeToTray';
const String _windowButtonsPlacementKey = 'desktop.windowButtons.placement';
const String _windowButtonsStyleKey = 'desktop.windowButtons.style';
const String _interfaceScaleKey = 'desktop.interfaceScale';

/// Chosen on a screen, unlike where the window was or what was seeded.
const Set<String> desktopSettingKeys = <String>{
  _closeToTrayKey,
  _windowButtonsPlacementKey,
  _windowButtonsStyleKey,
  _interfaceScaleKey,
};

const Set<String> desktopPreferenceKeys = <String>{
  autostartSeedKey,
  _closeToTrayKey,
  windowFrameKey,
  windowMaximizedKey,
  _windowButtonsPlacementKey,
  _windowButtonsStyleKey,
  _interfaceScaleKey,
};

enum WindowButtonsPlacement { left, right }

enum WindowButtonsStyle { dots, icons }

const AppLogger _logger = AppLogger('desktop');

@Riverpod(keepAlive: true)
Autostart autostart(Ref ref) =>
    Platform.isLinux ? LinuxAutostart() : const WindowsAutostart();

@Riverpod(keepAlive: true)
WindowGeometry windowGeometry(Ref ref) =>
    WindowGeometry(ref.watch(sharedPreferencesProvider));

@Riverpod(keepAlive: true)
Elevator elevator(Ref ref) =>
    Platform.isLinux ? const PolkitElevator() : const WindowsElevator();

@Riverpod(keepAlive: true)
DesktopWindow desktopWindow(Ref ref) {
  final window = ChannelDesktopWindow();
  ref.onDispose(window.dispose);
  return window;
}

@Riverpod(keepAlive: true)
DesktopTray desktopTray(Ref ref) {
  final tray = ChannelDesktopTray();
  ref.onDispose(tray.dispose);
  return tray;
}

@Riverpod(keepAlive: true)
TrayClicks trayClicks(Ref ref) =>
    TrayClicks(echoTime: ref.watch(desktopTrayProvider).echoTime);

@Riverpod(keepAlive: true)
RendererChoice rendererChoice(Ref ref) => const RegistryRendererChoice();

/// Overridden by `main`: the engine picks its renderer once, at creation.
@Riverpod(keepAlive: true)
bool startedOnLegacyRenderer(Ref ref) => false;

/// Overridden by `main` from [rendererRestartsArgument].
@Riverpod(keepAlive: true)
int startedAfterRendererRestarts(Ref ref) => 0;

/// The renderer of the next start.
@Riverpod()
class LegacyRendererController extends _$LegacyRendererController {
  @override
  bool build() => ref.watch(rendererChoiceProvider).legacy;

  void set({required bool legacy}) {
    if (legacy == state) return;
    if (ref.read(rendererChoiceProvider).setLegacy(legacy: legacy)) {
      state = legacy;
    }
  }
}

/// Not kept alive, so every visit re-reads the registry, which can be edited
/// from outside.
@Riverpod()
class AutostartController extends _$AutostartController {
  @override
  bool build() {
    if (!isDesktopShellSupported) return false;
    try {
      return ref.watch(autostartProvider).isEnabled;
    } on Exception catch (error, stackTrace) {
      _logger.warning('Could not read the autostart entry', error, stackTrace);
      return false;
    }
  }

  void set({required bool enabled}) {
    final autostart = ref.read(autostartProvider);
    autostart.setEnabled(
      enabled: enabled,
      minimized: ref.read(startMinimizedControllerProvider),
    );
    state = autostart.isEnabled;
    ref.invalidate(startMinimizedControllerProvider);
  }
}

/// Stored in the autostart registry entry itself, not as a setting.
@Riverpod()
class StartMinimizedController extends _$StartMinimizedController {
  @override
  bool build() {
    if (!isDesktopShellSupported) return true;
    try {
      final autostart = ref.watch(autostartProvider);
      return autostart.isEnabled ? autostart.startsMinimized : true;
    } on Exception catch (error, stackTrace) {
      _logger.warning('Could not read the autostart entry', error, stackTrace);
      return true;
    }
  }

  void set({required bool minimized}) {
    final autostart = ref.read(autostartProvider);
    if (!autostart.isEnabled) return;
    autostart.setEnabled(enabled: true, minimized: minimized);
    state = autostart.startsMinimized;
  }
}

/// A flag, not an argument: the close travels through the system, which
/// carries nothing of ours.
@Riverpod(keepAlive: true)
class QuitOnCloseController extends _$QuitOnCloseController {
  @override
  bool build() => false;

  void request() => state = true;

  /// Clears the flag: it applies to one close.
  bool take() {
    if (!state) return false;
    state = false;
    return true;
  }
}

/// A restart asked for by a screen. The shell makes it, as it alone puts the
/// tray icon back when the new copy does not start.
@Riverpod(keepAlive: true)
class RestartRequestController extends _$RestartRequestController {
  @override
  int build() => 0;

  void request() => state++;
}

/// Reads the file this window runs from, a test replaces it there.
@Riverpod(keepAlive: true)
Future<ExecutableStamp> Function() ownExecutable(Ref ref) =>
    () => executableStamp(Platform.resolvedExecutable);

/// First read with the window: asked later it could already be the new file.
@Riverpod(keepAlive: true)
Future<ExecutableStamp> launchedExecutable(Ref ref) =>
    ref.watch(ownExecutableProvider)();

/// Whether another build lies under this window, asked again on every change of
/// the service: an installer, or its rollback, restarts it.
@Riverpod(keepAlive: true)
Future<bool> executableReplaced(Ref ref) async {
  ref.watch(desktopServiceStatusProvider);
  final read = ref.watch(ownExecutableProvider);
  final launched = await ref.watch(launchedExecutableProvider.future);
  return await read() != launched;
}

/// On by default: a VPN that drops because a window closed is a surprise.
@Riverpod(keepAlive: true)
class CloseToTrayController extends _$CloseToTrayController {
  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(_closeToTrayKey) ?? true;

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(_closeToTrayKey, enabled);
  }
}

@Riverpod(keepAlive: true)
class WindowButtonsPlacementController
    extends _$WindowButtonsPlacementController {
  @override
  WindowButtonsPlacement build() =>
      enumNamed(
        WindowButtonsPlacement.values,
        ref
            .watch(sharedPreferencesProvider)
            .getString(_windowButtonsPlacementKey),
      ) ??
      WindowButtonsPlacement.left;

  Future<void> select(WindowButtonsPlacement placement) async {
    if (state == placement) return;
    state = placement;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_windowButtonsPlacementKey, placement.name);
  }
}

@Riverpod(keepAlive: true)
class WindowButtonsStyleController extends _$WindowButtonsStyleController {
  @override
  WindowButtonsStyle build() =>
      enumNamed(
        WindowButtonsStyle.values,
        ref.watch(sharedPreferencesProvider).getString(_windowButtonsStyleKey),
      ) ??
      WindowButtonsStyle.dots;

  Future<void> select(WindowButtonsStyle style) async {
    if (state == style) return;
    state = style;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_windowButtonsStyleKey, style.name);
  }
}

/// Percent on top of the system's own scale, which a 4K screen left at 100 %
/// does not apply.
@Riverpod(keepAlive: true)
class InterfaceScaleController extends _$InterfaceScaleController {
  static const List<int> steps = <int>[75, 100, 125, 150, 175, 200];

  static const int standard = 100;

  @override
  int build() {
    final stored = ref
        .watch(sharedPreferencesProvider)
        .getInt(_interfaceScaleKey);
    return stored != null && steps.contains(stored) ? stored : standard;
  }

  /// One step up or down, stopping at either end.
  Future<void> step({required bool up}) {
    final index = steps.indexOf(state) + (up ? 1 : -1);
    return select(steps[index.clamp(0, steps.length - 1)]);
  }

  Future<void> select(int percent) async {
    if (state == percent || !steps.contains(percent)) return;
    state = percent;
    await ref
        .read(sharedPreferencesProvider)
        .persistInt(_interfaceScaleKey, percent);
  }
}
