import 'dart:convert';

import 'package:flutter/services.dart';

import '../../domain/settings/app_hotkey.dart';
import '../config/json_read.dart';

/// The key by its hex identifier, not its layout-dependent label, so it means
/// the same key on another machine.
String encodeHotkey(Hotkey hotkey) => <String>[
  if (hotkey.control) 'ctrl',
  if (hotkey.alt) 'alt',
  if (hotkey.shift) 'shift',
  if (hotkey.meta) 'meta',
  'k${hotkey.key.keyId.toRadixString(16)}',
].join('+');

Hotkey? decodeHotkey(String text) {
  var control = false;
  var alt = false;
  var shift = false;
  var meta = false;
  LogicalKeyboardKey? key;

  for (final token in text.trim().toLowerCase().split('+')) {
    switch (token) {
      case 'ctrl':
        control = true;
      case 'alt':
        alt = true;
      case 'shift':
        shift = true;
      case 'meta':
        meta = true;
      default:
        if (!token.startsWith('k')) return null;
        final id = int.tryParse(token.substring(1), radix: 16);
        if (id == null) return null;
        key = LogicalKeyboardKey.findKeyByKeyId(id) ?? LogicalKeyboardKey(id);
    }
  }

  if (key == null) return null;
  return Hotkey(key, control: control, alt: alt, shift: shift, meta: meta);
}

/// An empty value is a deliberately cleared action, a missing one takes its
/// default. The two must differ, or a cleared combination comes back.
String encodeHotkeys(Map<HotkeyAction, Hotkey?> hotkeys) =>
    jsonEncode(<String, String>{
      for (final entry in hotkeys.entries)
        entry.key.name: entry.value == null ? '' : encodeHotkey(entry.value!),
    });

/// Read over the defaults.
Map<HotkeyAction, Hotkey?> decodeHotkeys(String? text) {
  final hotkeys = Map<HotkeyAction, Hotkey?>.of(defaultHotkeys);
  if (text == null || text.isEmpty) return hotkeys;

  final document = decodeJsonObject(text);
  if (document == null) return hotkeys;

  for (final entry in document.entries) {
    final action = HotkeyAction.byName(entry.key);
    final value = entry.value;
    if (action == null || value is! String) continue;
    hotkeys[action] = value.isEmpty ? null : decodeHotkey(value);
  }
  return hotkeys;
}
