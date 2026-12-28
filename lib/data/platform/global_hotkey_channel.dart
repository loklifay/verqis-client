import 'dart:async';

import 'package:flutter/services.dart';

import '../../core/logging/app_logger.dart';
import '../../domain/settings/app_hotkey.dart';
import 'channel_missing.dart';
import 'windows_virtual_keys.dart';

const AppLogger _logger = AppLogger('hotkey');

const String _methodChannelName = 'io.verqis.client/hotkey';
const String _eventChannelName = 'io.verqis.client/hotkey/pressed';

abstract interface class GlobalHotkeyChannel {
  bool get supported;

  /// Replaces any previous registration, null removes it. False means the
  /// system refused, usually because another app holds the combination, and
  /// the previous registration is gone either way.
  Future<bool> register(Hotkey? hotkey);

  Stream<void> get pressed;
}

final class WindowsGlobalHotkeyChannel implements GlobalHotkeyChannel {
  WindowsGlobalHotkeyChannel({MethodChannel? methods, EventChannel? events})
    : _methods = methods ?? const MethodChannel(_methodChannelName),
      _events = events ?? const EventChannel(_eventChannelName);

  final MethodChannel _methods;
  final EventChannel _events;

  Stream<void>? _pressed;

  @override
  bool get supported => true;

  @override
  Future<bool> register(Hotkey? hotkey) async {
    if (hotkey == null) return _invoke('unregisterHotkey', null);

    final virtualKey = windowsVirtualKey(hotkey.key);
    if (virtualKey == null) {
      _logger.warning('No virtual key for ${hotkey.label}');
      await _invoke('unregisterHotkey', null);
      return false;
    }
    return _invoke('registerHotkey', <String, Object?>{
      'virtualKey': virtualKey,
      'control': hotkey.control,
      'alt': hotkey.alt,
      'shift': hotkey.shift,
      'meta': hotkey.meta,
    });
  }

  Future<bool> _invoke(String method, Map<String, Object?>? arguments) async =>
      await invokeOrNull<bool>(
        _methods,
        method,
        _logger,
        'hotkey',
        arguments,
      ) ??
      false;

  @override
  Stream<void> get pressed => _pressed ??= _events
      .receiveBroadcastStream()
      .map<void>((_) {})
      .handleError((Object error, StackTrace stackTrace) {
        _logger.warning('Hotkey event stream error', error, stackTrace);
      })
      .asBroadcastStream();
}

final class NoGlobalHotkeyChannel implements GlobalHotkeyChannel {
  const NoGlobalHotkeyChannel();

  @override
  bool get supported => false;

  @override
  Future<bool> register(Hotkey? hotkey) async => false;

  @override
  Stream<void> get pressed => const Stream<void>.empty();
}
