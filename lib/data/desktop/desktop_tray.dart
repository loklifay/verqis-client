import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

import '../../core/logging/app_logger.dart';
import '../platform/channel_missing.dart';
import 'tray_icons.dart';

const AppLogger _logger = AppLogger('desktop');

enum TrayPress {
  /// The left button, or Enter or Space from the keyboard.
  click,

  /// The right button or the menu key.
  menu,

  /// The rest are items of a menu the system draws.
  open,
  toggle,
  quit,
}

/// Labels of the menu a status notifier shows, the Windows panel draws its own.
final class TrayMenu {
  const TrayMenu({
    required this.open,
    required this.toggle,
    required this.toggleEnabled,
    required this.quit,
  });

  final String open;
  final String toggle;
  final bool toggleEnabled;
  final String quit;
}

abstract interface class DesktopTray {
  Stream<TrayPress> get presses;

  /// The icon coming or going after [show] answered: Explorer restarted and
  /// the icon was added back, or every try at it was refused.
  Stream<bool> get availability;

  /// How long after the panel lost focus a press still counts as the one
  /// that took it away.
  Duration get echoTime;

  /// Whether an icon is on screen: without one a hidden window cannot be
  /// brought back.
  Future<bool> show({
    required bool connected,
    required String tooltip,
    required TrayMenu menu,
  });

  /// Nothing else removes it: one left by an ended process lingers until
  /// hovered.
  Future<void> remove();

  /// Whether a notice came out of the icon. Only the Windows icon has one.
  Future<bool> notify({required String title, required String text});
}

/// No native context menu on Windows: the panel is the menu, and it can show
/// a clock. On Linux a status notifier item carries a menu of its own, and is
/// absent where no host draws one.
final class ChannelDesktopTray implements DesktopTray {
  ChannelDesktopTray() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const MethodChannel _channel = MethodChannel('io.verqis.client/tray');

  final StreamController<TrayPress> _presses =
      StreamController<TrayPress>.broadcast();
  final StreamController<bool> _availability =
      StreamController<bool>.broadcast();
  Future<TrayIcons>? _icons;

  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(_presses.close());
    unawaited(_availability.close());
  }

  @override
  Stream<TrayPress> get presses => _presses.stream;

  @override
  Stream<bool> get availability => _availability.stream;

  /// Only the Windows icon is clicked rather than opened as a menu.
  @override
  Duration get echoTime => Platform.isWindows
      ? Duration(milliseconds: GetDoubleClickTime())
      : Duration.zero;

  Future<void> _onCall(MethodCall call) async {
    if ((call.method, call.arguments) case ('available', final bool shown)) {
      _availability.add(shown);
      return;
    }
    final press = switch ((call.method, call.arguments)) {
      ('pressed', 'click') => TrayPress.click,
      ('pressed', 'menu') => TrayPress.menu,
      ('pressed', 'open') => TrayPress.open,
      ('pressed', 'toggle') => TrayPress.toggle,
      ('pressed', 'quit') => TrayPress.quit,
      _ => null,
    };
    if (press == null) {
      _logger.warning('The tray sent ${call.method} ${call.arguments}');
      return;
    }
    _presses.add(press);
  }

  @override
  Future<bool> show({
    required bool connected,
    required String tooltip,
    required TrayMenu menu,
  }) async {
    try {
      final icons = await (_icons ??= TrayIcons.materialize());
      final shown = await _channel.invokeMethod<bool>('show', <String, Object?>{
        'icon': connected ? icons.connected : icons.idle,
        'tooltip': tooltip,
        'open': menu.open,
        'toggle': menu.toggle,
        'toggleEnabled': menu.toggleEnabled,
        'quit': menu.quit,
      });
      if (shown != true) _logger.warning('The tray icon was not shown');
      return shown ?? false;
    } on MissingPluginException catch (error, stackTrace) {
      _logger.warning('No tray plugin behind show', error, stackTrace);
    } on Exception catch (error, stackTrace) {
      _icons = null;
      _logger.warning('The tray icon could not be set', error, stackTrace);
    }
    return false;
  }

  @override
  Future<void> remove() async {
    await invokeOrNull<bool>(_channel, 'remove', _logger, 'tray');
  }

  @override
  Future<bool> notify({required String title, required String text}) async {
    if (!Platform.isWindows) return false;
    final shown = await invokeOrNull<bool>(
      _channel,
      'notify',
      _logger,
      'tray',
      <String, Object?>{'title': title, 'text': text},
    );
    return shown ?? false;
  }
}
