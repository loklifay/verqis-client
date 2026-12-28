import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/app_logger.dart';
import '../../data/desktop/desktop_tray.dart';
import '../../data/desktop/desktop_window.dart';
import '../../data/desktop/renderer_loss.dart';
import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/desktop/single_instance.dart';
import '../../data/desktop/windows_autostart.dart' show trayArgument;
import '../../data/platform/global_hotkey_channel.dart';
import '../../data/platform/platform_providers.dart';
export '../../data/platform/host_capabilities.dart' show hasRendererChoice;
import '../../domain/connection/connection_state.dart';
import '../../domain/settings/app_hotkey.dart';
import '../../features/home/connection_fallback_providers.dart';
import '../../features/home/connection_providers.dart';
import '../../features/home/next_attempt_providers.dart';
import '../../features/home/pause_control.dart';
import '../../features/settings/hotkey_providers.dart';
import '../../features/settings/profile_draft_leave.dart';
import '../../features/settings/settings_profiles_providers.dart';
import '../../features/settings/update_providers.dart';
import '../../l10n/app_localizations.dart';
import '../theme/theme_providers.dart';
import '../theme/tokens/tokens.dart';
import 'desktop_providers.dart';
import 'tray_clicks.dart';
import 'window_geometry.dart';
import 'tray_panel.dart';
import 'tray_panel_placement.dart';
import 'window_title_bar.dart';

const AppLogger _logger = AppLogger('desktop');

/// Mounted above the router, so it outlives every screen.
class DesktopShell extends ConsumerStatefulWidget {
  const DesktopShell({
    required this.child,
    this.exitProcess = exit,
    this.start = _startDetached,
    this.lock,
    super.key,
  });

  final Widget child;

  final void Function(int code) exitProcess;

  /// Starts the copy a restart hands over to.
  final DetachedStart start;

  /// The application's own unless given.
  final SingleInstanceLock? lock;

  @override
  ConsumerState<DesktopShell> createState() => _DesktopShellState();
}

/// One window in two shapes: a second window would need a second engine.
enum _Shape { window, panel }

class _DesktopShellState extends ConsumerState<DesktopShell> {
  late final DesktopWindow _window = ref.read(desktopWindowProvider);
  late final DesktopTray _tray = ref.read(desktopTrayProvider);
  late final TrayClicks _clicks = ref.read(trayClicksProvider);
  final FocusNode _panelFocus = FocusNode(debugLabel: 'Tray panel');

  StreamSubscription<void>? _launches;
  StreamSubscription<WindowEvent>? _windowEvents;
  StreamSubscription<TrayPress>? _trayPresses;
  StreamSubscription<bool>? _trayAvailability;
  Timer? _remember;

  /// Shape changes are serialized: a click, its blur and a second copy's focus
  /// request can all arrive while a panel is going up.
  Future<void> _transitions = Future<void>.value();

  _Shape _shape = _Shape.window;
  PointerScreen? _panelScreen;
  double? _panelHeight;
  Completer<double>? _panelMeasure;
  bool _panelPlaced = false;

  /// Null when the window was not on screen before the panel.
  WindowState? _windowBeforePanel;
  FocusNode? _focusBeforePanel;

  bool _quitting = false;
  bool _askingToQuit = false;

  /// Assumed until the tray answers, so a close before then still hides.
  bool _trayShown = true;

  /// Asks again after an icon refused while the window is put away, so the
  /// application is not left with neither.
  Timer? _trayRetry;

  /// Moves the time in the tooltip while the next try is counted down to: the
  /// window is usually put away by then.
  Timer? _trayCountdown;
  int _trayRefusals = 0;

  /// A maximized window meets the screen edges with square corners.
  bool _maximized = false;

  final DateTime _launchedAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    ref.read(launchedExecutableProvider);
    _windowEvents = _window.events.listen(_onWindowEvent);
    _trayPresses = _tray.presses.listen(_onTrayPress);
    _trayAvailability = _tray.availability.listen(
      (available) => unawaited(_onTrayAvailability(available)),
    );
    _launches = _window.launches.listen((_) => _serially(_openWindow));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_refreshTray());
  }

  @override
  void dispose() {
    _remember?.cancel();
    _trayRetry?.cancel();
    _trayCountdown?.cancel();
    unawaited(_launches?.cancel());
    unawaited(_windowEvents?.cancel());
    unawaited(_trayPresses?.cancel());
    unawaited(_trayAvailability?.cancel());
    unawaited(_tray.remove());
    _panelFocus.dispose();
    super.dispose();
  }

  double get _scale => ref.read(interfaceScaleControllerProvider) / 100;

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(
      interfaceScaleControllerProvider,
      (_, _) => _serially(_fitScale),
    );
    ref.listen<ConnectionStatus>(
      displayedConnectionStatusProvider,
      (_, _) => unawaited(_refreshTray()),
    );
    // The stage changes under an unchanged «connecting».
    ref.listen<ConnectingStage>(
      connectingStageControllerProvider,
      (_, _) => unawaited(_refreshTray()),
    );
    ref.listen<NextAttempt?>(nextAttemptProvider, (_, _) => _countTray());
    ref.listen<PauseEnd?>(
      pausedUntilControllerProvider,
      (_, _) => _countTray(),
    );
    ref.listen<AsyncValue<ServiceStatus>>(desktopServiceStatusProvider, (
      previous,
      next,
    ) {
      final back = switch (next.value) {
        ServiceStatus.unavailable || null => false,
        // An install rolled back leaves a newer window over the older service.
        ServiceStatus.outdated ||
        ServiceStatus.newer ||
        ServiceStatus.ready => true,
      };
      if (back && previous?.value != next.value) {
        unawaited(_restartIfReplaced());
      }
    });
    ref.listen<int>(
      restartRequestControllerProvider,
      (_, _) => unawaited(_restartInPlace()),
    );
    // Here: the asking screen may be gone by the time it hands over.
    ref.listen<UpdateState>(updateControllerProvider, (previous, next) {
      if (next is UpdateHandedOver && previous is! UpdateHandedOver) {
        unawaited(_quit());
      }
    });

    final panel = _shape == _Shape.panel;
    final shell = Stack(
      fit: StackFit.expand,
      children: [
        _Parked(
          parked: panel,
          child: _Captioned(child: widget.child),
        ),
        if (panel)
          Align(
            alignment: AlignmentDirectional.topStart,
            child: SizedBox(
              width: TrayPanel.size.width,
              child: CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(LogicalKeyboardKey.escape): () =>
                      _serially(_closePanel),
                },
                child: Focus(
                  focusNode: _panelFocus,
                  autofocus: true,
                  child: TrayPanel(
                    onOpen: () => _serially(_openWindow),
                    onQuit: () => unawaited(_requestQuit()),
                    onHeight: _fitPanel,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    if (!_roundsWindowCorners || _maximized) return shell;
    return ClipRRect(
      borderRadius: BorderRadius.circular(_windowCornerRadius),
      child: shell,
    );
  }

  /// A window narrower than the minimum at the new scale would lay its screens
  /// out below the size they are built for.
  Future<void> _fitScale() async {
    if (_shape == _Shape.panel) return;
    final minimum = minimumWindowSize * _scale;
    final pixels = minimum * View.of(context).devicePixelRatio;
    await _window.wearWindow(minimumSize: minimum);
    final placement = await _window.placement();
    if (placement == null || placement.state != WindowState.normal) return;
    final frame = placement.frame;
    if (frame.width >= pixels.width && frame.height >= pixels.height) return;
    await _window.move(
      Rect.fromLTWH(
        frame.left,
        frame.top,
        math.max(frame.width, pixels.width),
        math.max(frame.height, pixels.height),
      ),
    );
  }

  void _serially(Future<void> Function() step) {
    _transitions = _transitions
        .then((_) => mounted && !_quitting ? step() : null)
        .catchError((Object error, StackTrace stackTrace) {
          _logger.error('The window could not change shape', error, stackTrace);
        });
  }

  /// Keeps the tooltip counting while it names a moment to come.
  void _countTray() {
    final counts =
        ref.read(nextAttemptProvider) != null ||
        ref.read(pausedUntilControllerProvider) != null;
    _trayCountdown?.cancel();
    _trayCountdown = counts
        ? Timer.periodic(_trayCountdownStep, (_) => unawaited(_refreshTray()))
        : null;
    unawaited(_refreshTray());
  }

  /// The end of the pause the tray offers to cut short, or null.
  PauseEnd? _trayPause() {
    final pause = ref.read(pausedUntilControllerProvider);
    final status = ref.read(displayedConnectionStatusProvider);
    return pressResumes(status, pause) ? pause : null;
  }

  Future<void> _refreshTray() async {
    if (!mounted) return;
    final status = ref.read(displayedConnectionStatusProvider);
    final stage = ref.read(connectingStageControllerProvider);
    final next = ref.read(nextAttemptProvider);
    final pause = _trayPause();
    final l10n = AppLocalizations.of(context);
    _trayShown = await _tray.show(
      connected: status == ConnectionStatus.connected,
      tooltip:
          '${l10n.appTitle} — '
          '${trayStateLabel(l10n, status, stage: stage, next: next, pauseLeft: pause?.left)}',
      menu: TrayMenu(
        open: l10n.trayOpen,
        toggle: trayToggleLabel(l10n, status, paused: pause != null),
        toggleEnabled: status != ConnectionStatus.disconnecting,
        quit: l10n.trayQuit,
      ),
    );
    await _onTrayAvailability(_trayShown);
  }

  Future<void> _onTrayAvailability(bool available) async {
    _trayShown = available;
    if (available) {
      _trayRefusals = 0;
      _trayRetry?.cancel();
      _trayRetry = null;
    } else {
      await _recoverFromRefusedTray();
    }
  }

  Future<void> _recoverFromRefusedTray() async {
    if (_trayRetry != null || _shape == _Shape.panel || _quitting) return;
    final placement = await _window.placement();
    if (!mounted || placement == null || placement.visible) return;
    if (_trayRetry != null || _trayShown) return;
    if (_trayRefusals == _trayRetryDelays.length) {
      _logger.warning('The tray refused the icon; showing the window instead');
      _trayRefusals = 0;
      _serially(_openWindow);
      return;
    }
    _trayRetry = Timer(_trayRetryDelays[_trayRefusals++], () {
      _trayRetry = null;
      unawaited(_refreshTray());
    });
  }

  /// A click opens the window and the right button toggles the panel.
  /// A menu item says what it wants.
  void _onTrayPress(TrayPress press) {
    switch (press) {
      case TrayPress.click || TrayPress.open:
        _serially(_openWindow);
      case TrayPress.toggle:
        unawaited(pressConnect(ref, AppLocalizations.of(context)));
      case TrayPress.quit:
        unawaited(_requestQuit());
      case TrayPress.menu:
        if (!_clicks.takeMenu()) return;
        _serially(() => _shape == _Shape.panel ? _closePanel() : _openPanel());
    }
  }

  void _onWindowEvent(WindowEvent event) {
    switch (event) {
      case WindowEvent.blurred:
        // Hiding the window on the way into the panel raises a blur of its own.
        if (_shape == _Shape.panel && _panelPlaced) {
          _panelPlaced = false;
          _clicks.panelDismissed();
          _serially(_closePanel);
        }
      case WindowEvent.maximized || WindowEvent.unmaximized:
        final maximized = event == WindowEvent.maximized;
        if (maximized != _maximized) setState(() => _maximized = maximized);
        _rememberWindow();
      case WindowEvent.moved:
        _rememberWindow();
      case WindowEvent.closing:
        _onClose();
      case WindowEvent.rendererLost:
        unawaited(_restartAfterRendererLoss());
      case WindowEvent.installerWaits:
        unawaited(_quit());
    }
  }

  Future<void> _openPanel() async {
    if (_shape == _Shape.panel) return;
    final border = context.colors.textMuted;
    final screen = await _window.pointerScreen();
    if (screen == null || !mounted) return;
    await _writeGeometry();
    final before = await _window.placement();
    if (!mounted) return;

    _windowBeforePanel = before != null && before.visible ? before.state : null;
    if (_windowBeforePanel != null) await _window.conceal();
    _focusBeforePanel = FocusManager.instance.primaryFocus;
    setState(() => _shape = _Shape.panel);
    await _window.wearPanel(border: border);

    // Sized before shown, or it flashes an empty rectangle.
    final height = await _panelContentHeight();
    if (!mounted || _shape != _Shape.panel) return;
    _panelScreen = screen;
    _panelPlaced = true;
    await _window.reveal(frame: _panelFrame(screen, height));
    if (mounted && _shape == _Shape.panel) _panelFocus.requestFocus();
  }

  Rect _panelFrame(PointerScreen screen, double height) => placeTrayPanel(
    pointer: screen.pointer,
    workArea: screen.workArea,
    panel: Size(TrayPanel.size.width, height) * _scale * screen.scale,
    margin: 8 * screen.scale,
  );

  /// The frame is forced because a hidden window draws none of its own.
  /// The timeout keeps a silent window appearing.
  Future<double> _panelContentHeight() {
    if (_panelHeight case final known?) return Future<double>.value(known);
    final measure = Completer<double>();
    _panelMeasure = measure;
    SchedulerBinding.instance.scheduleForcedFrame();
    return measure.future.timeout(
      const Duration(milliseconds: 400),
      onTimeout: () => TrayPanel.size.height,
    );
  }

  void _fitPanel(double height) {
    _panelHeight = height;
    final measure = _panelMeasure;
    if (measure != null && !measure.isCompleted) {
      _panelMeasure = null;
      measure.complete(height);
      return;
    }
    final screen = _panelScreen;
    if (_panelPlaced && screen != null) {
      unawaited(_window.move(_panelFrame(screen, height)));
    }
  }

  /// Restores the window shape even when not showing it, or the next reveal
  /// would be frameless and topmost.
  Future<void> _closePanel({bool showWindow = false}) async {
    if (_shape != _Shape.panel) return;
    _panelPlaced = false;
    await _window.conceal();
    if (!mounted) return;
    setState(() => _shape = _Shape.window);
    await _window.wearWindow(minimumSize: minimumWindowSize * _scale);

    final before = _windowBeforePanel;
    _windowBeforePanel = null;
    if (showWindow) {
      await revealWindow(
        _window,
        ref.read(windowGeometryProvider),
        scale: _scale,
      );
    } else if (before != null) {
      await revealWindow(
        _window,
        ref.read(windowGeometryProvider),
        scale: _scale,
        minimized: before == WindowState.minimized,
      );
    }
    // An icon lost under the panel is not asked for again while it is up.
    if (!_trayShown) unawaited(_recoverFromRefusedTray());

    final focus = _focusBeforePanel;
    _focusBeforePanel = null;
    if (focus != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (focus.context != null) focus.requestFocus();
      });
    }
  }

  Future<void> _openWindow() async {
    if (_shape == _Shape.panel) {
      await _closePanel(showWindow: true);
      return;
    }
    await revealWindow(
      _window,
      ref.read(windowGeometryProvider),
      scale: _scale,
    );
  }

  void _rememberWindow() {
    if (_shape == _Shape.panel) return;
    _remember?.cancel();
    _remember = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(_writeGeometry()),
    );
  }

  /// Also called on the way into the panel and the tray, so an unmoved window
  /// does not come back centred on the panel's monitor.
  Future<void> _writeGeometry() async {
    _remember?.cancel();
    _remember = null;
    if (!mounted || _shape == _Shape.panel) return;
    final placement = await _window.placement();
    if (!mounted || placement == null || !placement.onScreen) return;
    final geometry = ref.read(windowGeometryProvider);
    final maximized = placement.state == WindowState.maximized;
    await geometry.writeMaximized(maximized: maximized);
    // A maximized frame is the screen, the restore frame is what comes back.
    final restore = maximized ? placement.restoreFrame : placement.frame;
    if (restore != null) await geometry.write(restore);
  }

  /// Closing hides, since the service holds the tunnel. Shift+close quits.
  void _onClose() {
    if (_quitting) return;
    final forced = ref.read(quitOnCloseControllerProvider.notifier).take();
    if (forced || !ref.read(closeToTrayControllerProvider)) {
      unawaited(_requestQuit());
      return;
    }
    _serially(() async {
      // An icon refused before Explorer was up is added later, unannounced.
      if (!_trayShown) await _refreshTray();
      if (!_trayShown) {
        unawaited(_requestQuit());
        return;
      }
      await _writeGeometry();
      await _window.conceal();
      // One lost on the way here is not asked for again behind an open window.
      if (!_trayShown) unawaited(_recoverFromRefusedTray());
    });
  }

  Future<void> _requestQuit() async {
    if (_askingToQuit) return;
    if (ref.read(unappliedDraftsProvider).isNotEmpty) {
      _askingToQuit = true;
      try {
        // The question stands in the window, which may be in the tray.
        _serially(_openWindow);
        if (!await confirmLosingDrafts(ref)) return;
      } finally {
        _askingToQuit = false;
      }
      if (!mounted) return;
    }
    if (!_mayHoldTunnel) {
      await _quit();
      return;
    }
    await ref.read(connectionFallbackControllerProvider.notifier).disconnect();
    if (!await _tunnelWentDown()) {
      _logger.warning('The tunnel did not go down; the window stays');
      _serially(_openWindow);
      return;
    }
    await _quit();
  }

  /// Through a stop already under way too: its end is what is waited for.
  Future<bool> _tunnelWentDown() async {
    final settled = Completer<ConnectionStatus>();
    final watching = ref.listenManual<ConnectionStatus>(
      connectionStateControllerProvider,
      (_, next) {
        if (next != ConnectionStatus.disconnecting && !settled.isCompleted) {
          settled.complete(next);
        }
      },
      fireImmediately: true,
    );
    try {
      final status = await settled.future.timeout(
        _stopWait,
        onTimeout: () => ConnectionStatus.disconnecting,
      );
      return status == ConnectionStatus.disconnected;
    } finally {
      watching.close();
    }
  }

  /// A failure after a refused stop may hide a tunnel still up, but only a
  /// service that answers could take it down.
  bool get _mayHoldTunnel => switch (ref.read(
    connectionStateControllerProvider,
  )) {
    ConnectionStatus.connected ||
    ConnectionStatus.connecting ||
    ConnectionStatus.disconnecting => true,
    ConnectionStatus.failed =>
      ref
              .read(connectionStateControllerProvider.notifier)
              .stopIsUnconfirmed() &&
          ref.read(desktopServiceStatusProvider).value == ServiceStatus.ready,
    ConnectionStatus.disconnected => false,
  };

  /// Only a replaced file restarts on its own: a service swapped by hand would
  /// otherwise restart the same old window forever.
  Future<void> _restartIfReplaced() async {
    final replaced = await ref.read(executableReplacedProvider.future);
    if (!replaced || _quitting) return;
    _logger.info('The application was updated under this window; restarting');
    await _restartInPlace();
  }

  Future<void> _restartAfterRendererLoss() async {
    if (_quitting) return;
    final restarts = nextRendererRestart(
      restarts: ref.read(startedAfterRendererRestartsProvider),
      uptime: DateTime.now().difference(_launchedAt),
    );
    if (restarts == null) {
      _logger.warning(
        'The graphics device was lost again right after a restart; '
        'leaving the window as it is',
      );
      return;
    }
    _logger.warning('The graphics device was lost; restarting');
    await _restartInPlace(
      arguments: <String>['$rendererRestartsArgument=$restarts'],
    );
  }

  /// The lock, the tray icon and the hotkey go to one new copy: a second
  /// attempt meanwhile would give them away while a failed one takes them back.
  Future<void> _restartInPlace({List<String> arguments = const []}) async {
    if (_quitting) return;
    _quitting = true;
    await _writeGeometry();
    // A window put away in the tray comes back there, not over the desktop.
    final placement = await _window.placement();
    final intoTray = _shape == _Shape.panel || !(placement?.visible ?? true);
    if (await restartDesktop(
      _window,
      _tray,
      intoTray: intoTray,
      arguments: arguments,
      hotkey: _heldGlobalHotkey(ref),
      start: widget.start,
      lock: widget.lock,
      exitProcess: widget.exitProcess,
    )) {
      return;
    }
    _quitting = false;
    if (mounted) unawaited(_refreshTray());
  }

  /// Takes a placement still settling before the window goes.
  /// A store that refuses it does not hold the quit.
  Future<void> _quit() async {
    if (_quitting) return;
    _quitting = true;
    try {
      await _writeGeometry();
    } on Object catch (error) {
      _logger.warning('The window placement was not kept', error);
    }
    await quitDesktop(_window, _tray, exitProcess: widget.exitProcess);
  }
}

/// Keeps the app in the tree under the panel, laid out at the window's last
/// size so screens never lay out at panel size.
class _Parked extends StatefulWidget {
  const _Parked({required this.parked, required this.child});

  final bool parked;
  final Widget child;

  @override
  State<_Parked> createState() => _ParkedState();
}

class _ParkedState extends State<_Parked> {
  Size? _windowSize;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if (!widget.parked) _windowSize = media.size;
    final size = _windowSize ?? media.size;
    return Offstage(
      offstage: widget.parked,
      child: TickerMode(
        enabled: !widget.parked,
        child: ExcludeFocus(
          excluding: widget.parked,
          child: MediaQuery(
            data: media.copyWith(size: size),
            child: OverflowBox(
              alignment: AlignmentDirectional.topStart,
              minWidth: size.width,
              maxWidth: size.width,
              minHeight: size.height,
              maxHeight: size.height,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class _Captioned extends ConsumerWidget {
  const _Captioned({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final placement = ref.watch(windowButtonsPlacementControllerProvider);
    final style = ref.watch(windowButtonsStyleControllerProvider);
    // Over the content, not above it, or overlays would stop at its edge.
    return Stack(
      children: [
        WindowCaptionScope(
          buttonsOnLeft: placement == WindowButtonsPlacement.left,
          buttonsWidth: WindowTitleBar.buttonsWidth(
            context,
            style,
            floating: ref.watch(panelFrameControllerProvider).floating,
          ),
          child: child,
        ),
        const Align(alignment: Alignment.topCenter, child: WindowTitleBar()),
      ],
    );
  }
}

bool get isDesktopShellSupported => Platform.isWindows || Platform.isLinux;

/// Windows rounds the window itself, a GTK window is a transparent rectangle
/// whose corners Flutter cuts.
bool get _roundsWindowCorners => Platform.isLinux;

/// As Windows 11 rounds its windows.
const double _windowCornerRadius = 8;

/// How long a confirmed quit waits for the tunnel to report it is down.
const Duration _stopWait = Duration(seconds: 15);

const Duration _trayCountdownStep = Duration(seconds: 5);

/// Half a minute in all before the window is shown in the icon's place.
const List<Duration> _trayRetryDelays = [
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
  Duration(seconds: 16),
];

/// Centred at the default size when no frame is remembered.
Future<void> revealWindow(
  DesktopWindow window,
  WindowGeometry geometry, {
  required double scale,
  bool minimized = false,
}) => window.reveal(
  frame: geometry.read(),
  size: defaultWindowSize * scale,
  state: minimized
      ? WindowState.minimized
      : geometry.readMaximized()
      ? WindowState.maximized
      : WindowState.normal,
  activate: !minimized,
);

/// Exits hard: the VM would wait for the isolate blocked in the service pipe
/// read, leaving the window hanging for seconds.
Future<void> quitDesktop(
  DesktopWindow window,
  DesktopTray tray, {
  void Function(int code) exitProcess = exit,
}) async {
  await tray.remove();
  await window.destroy();
  exitProcess(0);
}

/// A global hotkey this copy holds and a copy started in its place takes up.
typedef GlobalHotkeyHold = ({GlobalHotkeyChannel channel, Hotkey hotkey});

/// Null where nothing is registered.
GlobalHotkeyHold? _heldGlobalHotkey(WidgetRef ref) {
  final channel = ref.read(globalHotkeyChannelProvider);
  final hotkey = ref.read(globalHotkeyControllerProvider);
  if (!channel.supported || hotkey == null) return null;
  return (channel: channel, hotkey: hotkey);
}

typedef DetachedStart = Future<void> Function(
  String executable,
  List<String> arguments,
);

Future<void> _startDetached(String executable, List<String> arguments) =>
    Process.start(executable, arguments, mode: ProcessStartMode.detached);

/// Starts a new copy: the engine picks its renderer at creation. The lock and
/// [hotkey] are let go first, so the new copy does not hand itself over.
/// False when it did not start, and this copy takes both back.
Future<bool> restartDesktop(
  DesktopWindow window,
  DesktopTray tray, {
  bool intoTray = false,
  List<String> arguments = const [],
  GlobalHotkeyHold? hotkey,
  SingleInstanceLock? lock,
  DetachedStart start = _startDetached,
  void Function(int code) exitProcess = exit,
}) async {
  final instance = lock ?? applicationInstanceLock;
  await tray.remove();
  await window.holdLock(held: false);
  instance.release();
  if (hotkey != null) await hotkey.channel.register(null);
  try {
    await start(Platform.resolvedExecutable, <String>[
      if (intoTray) trayArgument,
      ...arguments,
    ]);
  } on ProcessException catch (error) {
    _logger.error('The application did not start again', error);
    final claim = instance.claim();
    if (claim is! InstanceLockTaken) {
      // Unavailable keeps the window without the lock, launches go to the holder.
      await window.holdLock(held: claim is InstanceLockHeld);
      if (hotkey != null && !await hotkey.channel.register(hotkey.hotkey)) {
        _logger.warning('${hotkey.hotkey.label} was taken while let go');
      }
      return false;
    }
    _logger.info('Another copy took the lock meanwhile; leaving to it');
  }
  await window.destroy();
  exitProcess(0);
  return true;
}
