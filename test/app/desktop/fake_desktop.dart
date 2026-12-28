import 'dart:async';
import 'dart:ui';

import 'package:verqis_client/data/desktop/desktop_tray.dart';
import 'package:verqis_client/data/desktop/desktop_window.dart';

final class FakeDesktopWindow implements DesktopWindow {
  final StreamController<WindowEvent> _events =
      StreamController<WindowEvent>.broadcast();
  final StreamController<void> _launches = StreamController<void>.broadcast();
  final StreamController<String> _links = StreamController<String>.broadcast();

  WindowPlacement current = const WindowPlacement(
    frame: Rect.fromLTWH(100, 100, 1100, 720),
    state: WindowState.normal,
    visible: true,
  );

  PointerScreen screen = const PointerScreen(
    pointer: Offset(1850, 1060),
    workArea: Rect.fromLTWH(0, 0, 1920, 1040),
    scale: 1.5,
  );

  final List<({Rect? frame, WindowState state, bool activate})> reveals = [];
  bool wearsPanel = false;

  final List<String?> forwarded = <String?>[];
  bool runningCopy = true;

  /// What the window was last told about the single-instance lock.
  bool? holdsLock;
  final List<({String title, String message})> alerts = [];

  void emit(WindowEvent event) => _events.add(event);

  void launch({String? link}) {
    if (link != null) _links.add(link);
    _launches.add(null);
  }

  final StreamController<List<String>> _drops =
      StreamController<List<String>>.broadcast();

  void drop(List<String> paths) => _drops.add(paths);

  Future<void> dispose() async {
    await _events.close();
    await _launches.close();
    await _links.close();
    await _drops.close();
  }

  @override
  Stream<WindowEvent> get events => _events.stream;

  @override
  Stream<void> get launches => _launches.stream;

  @override
  Stream<String> get launchedLinks => _links.stream;

  @override
  Stream<List<String>> get drops => _drops.stream;

  @override
  Future<bool> forwardLaunch({String? link}) async {
    forwarded.add(link);
    return runningCopy;
  }

  @override
  Future<void> alert({required String title, required String message}) async {
    alerts.add((title: title, message: message));
  }

  Future<void>? placementHeld;

  @override
  Future<WindowPlacement?> placement() async {
    final held = placementHeld;
    placementHeld = null;
    await held;
    return current;
  }

  @override
  Future<PointerScreen?> pointerScreen() async => screen;

  @override
  Future<void> reveal({
    Rect? frame,
    Size size = Size.zero,
    WindowState state = WindowState.normal,
    bool activate = true,
  }) async {
    reveals.add((frame: frame, state: state, activate: activate));
    current = WindowPlacement(
      frame: frame ?? Offset.zero & size,
      state: state,
      visible: true,
    );
  }

  @override
  Future<void> move(Rect frame) async {
    current = WindowPlacement(
      frame: frame,
      state: current.state,
      visible: current.visible,
    );
  }

  @override
  Future<void> conceal() async {
    current = WindowPlacement(
      frame: current.frame,
      state: current.state,
      visible: false,
    );
  }

  @override
  Future<void> watchForeignShows() async {}

  @override
  Future<void> wearPanel({required Color border}) async => wearsPanel = true;

  @override
  Future<void> wearWindow({required Size minimumSize}) async =>
      wearsPanel = false;

  final List<String> asked = <String>[];

  @override
  Future<void> minimize() async => asked.add('minimize');

  @override
  Future<void> maximize() async {
    asked.add('maximize');
    current = WindowPlacement(
      frame: current.frame,
      state: WindowState.maximized,
      visible: current.visible,
      restoreFrame: current.frame,
    );
    _events.add(WindowEvent.maximized);
  }

  @override
  Future<void> unmaximize() async {
    asked.add('unmaximize');
    current = WindowPlacement(
      frame: current.frame,
      state: WindowState.normal,
      visible: current.visible,
    );
    _events.add(WindowEvent.unmaximized);
  }

  @override
  Future<void> close() async => asked.add('close');

  @override
  Future<void> startDragging() async => asked.add('startDragging');

  final List<String> icons = <String>[];

  @override
  Future<void> holdLock({required bool held}) async => holdsLock = held;

  @override
  Future<void> setIcon(String path) async {
    asked.add('setIcon');
    icons.add(path);
  }

  @override
  Future<void> destroy() async => asked.add('destroy');
}

final class FakeDesktopTray implements DesktopTray {
  final StreamController<TrayPress> _presses =
      StreamController<TrayPress>.broadcast();
  final StreamController<bool> _availability =
      StreamController<bool>.broadcast();

  String? tooltip;
  bool? connected;
  TrayMenu? menu;
  bool removed = false;

  /// Whether a host draws the icon.
  bool shows = true;

  void click() => _presses.add(TrayPress.click);

  void rightClick() => _presses.add(TrayPress.menu);

  /// The shell taking the icon back, or adding it again, on its own.
  void available(bool available) {
    shows = available;
    _availability.add(available);
  }

  Future<void> dispose() async {
    await _presses.close();
    await _availability.close();
  }

  @override
  Stream<TrayPress> get presses => _presses.stream;

  @override
  Stream<bool> get availability => _availability.stream;

  @override
  Duration get echoTime => const Duration(milliseconds: 500);

  void press(TrayPress press) => _presses.add(press);

  @override
  Future<bool> show({
    required bool connected,
    required String tooltip,
    required TrayMenu menu,
  }) async {
    this.connected = connected;
    this.tooltip = tooltip;
    this.menu = menu;
    if (shows) removed = false;
    return shows;
  }

  @override
  Future<void> remove() async => removed = true;

  final List<({String title, String text})> notices = [];

  @override
  Future<bool> notify({required String title, required String text}) async {
    if (!shows) return false;
    notices.add((title: title, text: text));
    return true;
  }
}
