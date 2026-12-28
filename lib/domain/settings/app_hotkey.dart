import 'package:meta/meta.dart';
import 'package:flutter/services.dart';

/// One combination per action: a second default would keep working
/// invisibly beside the one a row shows.
enum HotkeyAction {
  toggleTunnel,
  openSettings,
  searchSettings,
  privacy,
  quit,
  zoomIn,
  zoomOut,
  zoomReset;

  /// The interface scale exists only on a desktop.
  bool get desktopOnly =>
      this == zoomIn || this == zoomOut || this == zoomReset;

  static HotkeyAction? byName(String name) {
    for (final action in values) {
      if (action.name == name) return action;
    }
    return null;
  }
}

/// [key] is logical, so a combination survives a layout change.
@immutable
final class Hotkey {
  const Hotkey(
    this.key, {
    this.control = false,
    this.shift = false,
    this.alt = false,
    this.meta = false,
  });

  final LogicalKeyboardKey key;
  final bool control;
  final bool shift;
  final bool alt;
  final bool meta;

  bool get hasModifier => control || shift || alt || meta;

  /// English on purpose: the letters on the keycaps read the same in every locale.
  String get label => keycaps.join(' + ');

  List<String> get keycaps => <String>[
    ...modifierLabels(control: control, shift: shift, alt: alt, meta: meta),
    _keyLabelOf(key),
  ];

  @override
  bool operator ==(Object other) =>
      other is Hotkey &&
      other.key == key &&
      other.control == control &&
      other.shift == shift &&
      other.alt == alt &&
      other.meta == meta;

  @override
  int get hashCode => Object.hash(key, control, shift, alt, meta);

  @override
  String toString() => label;
}

List<String> modifierLabels({
  required bool control,
  required bool shift,
  required bool alt,
  required bool meta,
}) => <String>[
  if (control) 'Ctrl',
  if (alt) 'Alt',
  if (shift) 'Shift',
  if (meta) 'Win',
];

/// [LogicalKeyboardKey.keyLabel] is a space for the space bar and empty for a
/// function key, and `debugName` is null in release, so those names live here.
String _keyLabelOf(LogicalKeyboardKey key) {
  final named = _namedKeys[key.keyId];
  if (named != null) return named;

  final function = _functionKeys.indexOf(key.keyId);
  if (function >= 0) return 'F${function + 1}';

  final label = key.keyLabel;
  return label.trim().isEmpty ? 'U+${key.keyId.toRadixString(16)}' : label;
}

/// Keyed by the identifier: a map whose keys override `==` cannot be constant.
final Map<int, String> _namedKeys = <int, String>{
  LogicalKeyboardKey.space.keyId: 'Space',
  LogicalKeyboardKey.enter.keyId: 'Enter',
  LogicalKeyboardKey.numpadEnter.keyId: 'Numpad Enter',
  LogicalKeyboardKey.escape.keyId: 'Esc',
  LogicalKeyboardKey.tab.keyId: 'Tab',
  LogicalKeyboardKey.backspace.keyId: 'Backspace',
  LogicalKeyboardKey.delete.keyId: 'Delete',
  LogicalKeyboardKey.insert.keyId: 'Insert',
  LogicalKeyboardKey.home.keyId: 'Home',
  LogicalKeyboardKey.end.keyId: 'End',
  LogicalKeyboardKey.pageUp.keyId: 'Page Up',
  LogicalKeyboardKey.pageDown.keyId: 'Page Down',
  LogicalKeyboardKey.arrowUp.keyId: '↑',
  LogicalKeyboardKey.arrowDown.keyId: '↓',
  LogicalKeyboardKey.arrowLeft.keyId: '←',
  LogicalKeyboardKey.arrowRight.keyId: '→',
  LogicalKeyboardKey.pause.keyId: 'Pause',
  LogicalKeyboardKey.printScreen.keyId: 'Print Screen',
  LogicalKeyboardKey.scrollLock.keyId: 'Scroll Lock',
};

final List<int> _functionKeys = <int>[
  LogicalKeyboardKey.f1.keyId,
  LogicalKeyboardKey.f2.keyId,
  LogicalKeyboardKey.f3.keyId,
  LogicalKeyboardKey.f4.keyId,
  LogicalKeyboardKey.f5.keyId,
  LogicalKeyboardKey.f6.keyId,
  LogicalKeyboardKey.f7.keyId,
  LogicalKeyboardKey.f8.keyId,
  LogicalKeyboardKey.f9.keyId,
  LogicalKeyboardKey.f10.keyId,
  LogicalKeyboardKey.f11.keyId,
  LogicalKeyboardKey.f12.keyId,
];

/// Otherwise the first modifier held down would be recorded as the whole
/// combination.
bool isModifierKey(LogicalKeyboardKey key) => _modifiers.contains(key.keyId);

final Set<int> _modifiers = <int>{
  LogicalKeyboardKey.control.keyId,
  LogicalKeyboardKey.controlLeft.keyId,
  LogicalKeyboardKey.controlRight.keyId,
  LogicalKeyboardKey.shift.keyId,
  LogicalKeyboardKey.shiftLeft.keyId,
  LogicalKeyboardKey.shiftRight.keyId,
  LogicalKeyboardKey.alt.keyId,
  LogicalKeyboardKey.altLeft.keyId,
  LogicalKeyboardKey.altRight.keyId,
  LogicalKeyboardKey.meta.keyId,
  LogicalKeyboardKey.metaLeft.keyId,
  LogicalKeyboardKey.metaRight.keyId,
  LogicalKeyboardKey.capsLock.keyId,
  LogicalKeyboardKey.numLock.keyId,
  LogicalKeyboardKey.fn.keyId,
};

/// The privacy one exists because it has to work while a recording is already
/// running.
const Map<HotkeyAction, Hotkey> defaultHotkeys = <HotkeyAction, Hotkey>{
  HotkeyAction.toggleTunnel: Hotkey(LogicalKeyboardKey.space),
  HotkeyAction.openSettings: Hotkey(LogicalKeyboardKey.comma, control: true),
  HotkeyAction.searchSettings: Hotkey(LogicalKeyboardKey.keyF, control: true),
  HotkeyAction.privacy: Hotkey(LogicalKeyboardKey.keyH, control: true),
  HotkeyAction.quit: Hotkey(LogicalKeyboardKey.keyQ, control: true),
  HotkeyAction.zoomIn: Hotkey(LogicalKeyboardKey.equal, control: true),
  HotkeyAction.zoomOut: Hotkey(LogicalKeyboardKey.minus, control: true),
  HotkeyAction.zoomReset: Hotkey(LogicalKeyboardKey.digit0, control: true),
};

/// Only the tunnel: a system hotkey is taken from every other application.
/// None is bound by default.
const HotkeyAction globalHotkeyAction = HotkeyAction.toggleTunnel;

enum HotkeyProblem { notACombination, globalNeedsModifier }

HotkeyProblem? hotkeyProblem(Hotkey hotkey, {required bool global}) {
  if (isModifierKey(hotkey.key)) return HotkeyProblem.notACombination;
  if (global && !hotkey.hasModifier) return HotkeyProblem.globalNeedsModifier;
  return null;
}
