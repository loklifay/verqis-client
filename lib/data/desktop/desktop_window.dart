import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/logging/app_logger.dart';
import '../platform/channel_missing.dart';

const AppLogger _logger = AppLogger('desktop');

enum WindowState { normal, maximized, minimized }

/// [frame] is in physical pixels.
final class WindowPlacement {
  const WindowPlacement({
    required this.frame,
    required this.state,
    required this.visible,
    this.restoreFrame,
  });

  final Rect frame;
  final WindowState state;
  final bool visible;

  /// Where the window goes back to when it is no longer maximized or
  /// minimized, null where the runner does not say.
  final Rect? restoreFrame;

  bool get onScreen => visible && state != WindowState.minimized;
}

final class PointerScreen {
  const PointerScreen({
    required this.pointer,
    required this.workArea,
    required this.scale,
  });

  final Offset pointer;
  final Rect workArea;
  final double scale;
}

/// [moved] is only a move or resize by hand, never one the app asked for.
/// [rendererLost] is the graphics device gone from under the engine.
/// [installerWaits] is an installer about to replace the files of the app.
enum WindowEvent {
  blurred,
  moved,
  maximized,
  unmaximized,
  closing,
  rendererLost,
  installerWaits,
}

/// Also the tray panel. Frames are in physical pixels: each monitor of one
/// desktop may have its own scale.
abstract interface class DesktopWindow {
  Stream<WindowEvent> get events;

  /// A later start of the app was handed to this copy. Those from before the
  /// first listen arrive as one.
  Stream<void> get launches;

  /// The links of the starts handed over, each once and in the order handed,
  /// those from before the listen included. One listener takes them.
  Stream<String> get launchedLinks;

  /// Paths of the files dragged onto the window, a drop at a time.
  Stream<List<String>> get drops;

  /// Whether a running copy of the same account and session took this start.
  Future<bool> forwardLaunch({String? link});

  /// Whether this copy holds the single-instance lock: only the holder takes
  /// the starts handed over, so a copy restarting in its place passes them on.
  Future<void> holdLock({required bool held});

  /// A message box of the system's, for a copy that never shows a window.
  Future<void> alert({required String title, required String message});

  Future<WindowPlacement?> placement();

  Future<PointerScreen?> pointerScreen();

  /// Completes once drawn. Without [frame] it centres the logical [size]. A
  /// frame no monitor shows enough of is pulled onto the nearest one.
  Future<void> reveal({
    Rect? frame,
    Size size = Size.zero,
    WindowState state = WindowState.normal,
    bool activate = true,
  });

  Future<void> move(Rect frame);

  Future<void> conceal();

  /// No frame, no minimum size, above everything else and off the taskbar,
  /// with rounded corners and a hairline [border].
  Future<void> wearPanel({required Color border});

  Future<void> wearWindow({required Size minimumSize});

  Future<void> minimize();

  Future<void> maximize();

  Future<void> unmaximize();

  /// Answered with [WindowEvent.closing], the window is not destroyed.
  Future<void> close();

  Future<void> startDragging();

  Future<void> setIcon(String path);

  Future<void> destroy();

  /// Logs each show of the window no [reveal] asked for, those from before the
  /// engine existed included, with the program then in front. Windows only.
  Future<void> watchForeignShows();
}

/// The Windows and GTK runners answer the same channel, GTK has no pointer to
/// place a panel by and, under Wayland, no position of its own.
final class ChannelDesktopWindow implements DesktopWindow {
  /// [holdsRendererLoss]: the runner keeps a lost graphics device until it is
  /// taken, which only the Windows one does.
  ChannelDesktopWindow({bool? holdsRendererLoss})
    : _holdsRendererLoss = holdsRendererLoss ?? Platform.isWindows {
    _channel.setMethodCallHandler(_onCall);
  }

  static const MethodChannel _channel = MethodChannel(
    'io.verqis.client/window',
  );
  final bool _holdsRendererLoss;

  /// Nobody may listen yet when the device goes, at start above all, and a
  /// broadcast drops what nobody hears, so the loss waits in the runner.
  late final StreamController<WindowEvent> _events =
      StreamController<WindowEvent>.broadcast(onListen: _takeRendererLoss);

  /// The shell listens only once it is built, and a broadcast drops what
  /// nobody hears.
  late final StreamController<void> _launches =
      StreamController<void>.broadcast(onListen: _announceHeldLaunch);
  bool _launchHeld = false;
  final StreamController<void> _queued = StreamController<void>.broadcast();
  final StreamController<List<String>> _drops =
      StreamController<List<String>>.broadcast();

  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(_events.close());
    unawaited(_launches.close());
    unawaited(_queued.close());
    unawaited(_drops.close());
  }

  @override
  Stream<WindowEvent> get events => _events.stream;

  @override
  Stream<void> get launches => _launches.stream;

  /// The runner holds a handed-over link until it is taken, and answers the
  /// copy only once it holds it: a link Dart never heard of is not lost.
  @override
  Stream<String> get launchedLinks {
    StreamSubscription<void>? nudges;
    var taking = Future<void>.value();
    late final StreamController<String> links;
    void take() => taking = taking.then((_) async {
      final taken = await _invoke<List<Object?>>('takeLaunches') ?? const [];
      for (final link in taken) {
        if (link case final String text when text.isNotEmpty) links.add(text);
      }
    });
    links = StreamController<String>(
      onListen: () {
        nudges = _queued.stream.listen((_) => take());
        take();
      },
      onCancel: () => nudges?.cancel(),
    );
    return links.stream;
  }

  @override
  Stream<List<String>> get drops => _drops.stream;

  Future<void> _onCall(MethodCall call) async {
    if (call.method == 'launched') {
      _queued.add(null);
      _launchHeld = true;
      if (_launches.hasListener) _announceHeldLaunch();
      return;
    }
    if (call.method == 'shownByOther') {
      _logForeignShow(call.arguments);
      return;
    }
    if (call case MethodCall(
      method: 'dropped',
      arguments: final List<Object?> paths,
    )) {
      _drops.add([
        for (final path in paths)
          if (path case final String file when file.isNotEmpty) file,
      ]);
      return;
    }
    final event = switch ((call.method, call.arguments)) {
      ('event', 'blurred') => WindowEvent.blurred,
      ('event', 'moved') => WindowEvent.moved,
      ('event', 'maximized') => WindowEvent.maximized,
      ('event', 'unmaximized') => WindowEvent.unmaximized,
      ('event', 'closing') => WindowEvent.closing,
      ('event', 'rendererLost') => WindowEvent.rendererLost,
      ('event', 'installerWaits') => WindowEvent.installerWaits,
      _ => null,
    };
    if (event == null) {
      _logger.warning('The window sent ${call.method} ${call.arguments}');
      return;
    }
    if (event == WindowEvent.rendererLost && _holdsRendererLoss) {
      if (_events.hasListener) await _takeRendererLoss();
      return;
    }
    _events.add(event);
  }

  void _announceHeldLaunch() {
    if (!_launchHeld) return;
    _launchHeld = false;
    _launches.add(null);
  }

  Future<void> _takeRendererLoss() async {
    if (!_holdsRendererLoss) return;
    if (await _invoke<bool>('takeRendererLoss') ?? false) {
      _events.add(WindowEvent.rendererLost);
    }
  }

  @override
  Future<WindowPlacement?> placement() async {
    final answer = await _invoke<Map<Object?, Object?>>('placement');
    if (answer case {
      'frame': [
        final int left,
        final int top,
        final int right,
        final int bottom,
      ],
      'maximized': final bool maximized,
      'minimized': final bool minimized,
      'visible': final bool visible,
    }) {
      return WindowPlacement(
        frame: Rect.fromLTRB(
          left.toDouble(),
          top.toDouble(),
          right.toDouble(),
          bottom.toDouble(),
        ),
        restoreFrame: switch (answer['restore']) {
          [final int left, final int top, final int right, final int bottom] =>
            Rect.fromLTRB(
              left.toDouble(),
              top.toDouble(),
              right.toDouble(),
              bottom.toDouble(),
            ),
          _ => null,
        },
        state: minimized
            ? WindowState.minimized
            : maximized
            ? WindowState.maximized
            : WindowState.normal,
        visible: visible,
      );
    }
    return null;
  }

  @override
  Future<PointerScreen?> pointerScreen() async {
    final answer = await _invoke<Map<Object?, Object?>>('pointer');
    if (answer case {
      'point': [final int x, final int y],
      'workArea': [
        final int left,
        final int top,
        final int right,
        final int bottom,
      ],
      'scale': final double scale,
    }) {
      return PointerScreen(
        pointer: Offset(x.toDouble(), y.toDouble()),
        workArea: Rect.fromLTRB(
          left.toDouble(),
          top.toDouble(),
          right.toDouble(),
          bottom.toDouble(),
        ),
        scale: scale,
      );
    }
    return null;
  }

  @override
  Future<void> reveal({
    Rect? frame,
    Size size = Size.zero,
    WindowState state = WindowState.normal,
    bool activate = true,
  }) async {
    final drawn = await _invoke<bool>('reveal', <String, Object?>{
      if (frame != null) 'frame': _sides(frame),
      'width': size.width,
      'height': size.height,
      'state': state.name,
      'activate': activate,
    });
    if (drawn == false) {
      _logger.warning('The window was shown before the engine drew into it');
    }
  }

  @override
  Future<void> move(Rect frame) async {
    await _invoke<bool>('move', <String, Object?>{'frame': _sides(frame)});
  }

  @override
  Future<void> conceal() async {
    await _invoke<bool>('conceal');
  }

  @override
  Future<void> wearPanel({required Color border}) async {
    await _invoke<bool>('wear', <String, Object?>{
      'shape': 'panel',
      'border': border.toARGB32(),
    });
  }

  @override
  Future<void> wearWindow({required Size minimumSize}) async {
    await _invoke<bool>('wear', <String, Object?>{
      'shape': 'window',
      'minimumWidth': minimumSize.width,
      'minimumHeight': minimumSize.height,
    });
  }

  @override
  Future<void> minimize() => _invoke<bool>('minimize');

  @override
  Future<void> maximize() => _invoke<bool>('maximize');

  @override
  Future<void> unmaximize() => _invoke<bool>('unmaximize');

  @override
  Future<void> close() => _invoke<bool>('close');

  @override
  Future<void> startDragging() => _invoke<bool>('drag');

  @override
  Future<void> setIcon(String path) async {
    final applied = await _invoke<bool>('icon', <String, Object?>{
      'path': path,
    });
    if (applied == false) _logger.warning('The window icon was not applied');
  }

  @override
  Future<void> destroy() => _invoke<bool>('destroy');

  @override
  Future<void> watchForeignShows() async {
    final shows = await _invoke<List<Object?>>('watchForeignShows');
    shows?.forEach(_logForeignShow);
  }

  void _logForeignShow(Object? show) {
    if (show case {
      'afterMs': final int after,
      'otherThread': final bool otherThread,
      'program': final String program,
      'windowClass': final String windowClass,
    }) {
      _logger.warning(
        'The window was shown without a reveal ${after}ms after start, '
        'from ${otherThread ? 'another' : 'this'} thread, '
        'with $program ($windowClass) in front',
      );
    }
  }

  @override
  Future<bool> forwardLaunch({String? link}) async =>
      await _invoke<bool>('forwardLaunch', <String, Object?>{
        'link': link ?? '',
      }) ??
      false;

  @override
  Future<void> holdLock({required bool held}) => tellLockHeld(held: held);

  /// [holdLock] before any window is built: a start handed over while the
  /// app is still starting waits in the runner's queue.
  static Future<void> tellLockHeld({required bool held}) => invokeOrNull<bool>(
    _channel,
    'holdLock',
    _logger,
    'window',
    <String, Object?>{'held': held},
  );

  @override
  Future<void> alert({required String title, required String message}) =>
      _invoke<bool>('alert', <String, Object?>{
        'title': title,
        'message': message,
      });

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? arguments]) =>
      invokeOrNull<T>(_channel, method, _logger, 'window', arguments);

  static List<int> _sides(Rect frame) => <int>[
    frame.left.round(),
    frame.top.round(),
    frame.right.round(),
    frame.bottom.round(),
  ];
}
