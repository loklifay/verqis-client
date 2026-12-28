import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/settings/hotkey_codec.dart';
import '../../domain/settings/app_hotkey.dart';
import '../../data/settings/preference_writes.dart';

part 'hotkey_providers.g.dart';

const String _hotkeysKey = 'app.hotkeys';
const String _globalHotkeyKey = 'app.globalHotkey';

const Set<String> hotkeyPreferenceKeys = <String>{
  _hotkeysKey,
  _globalHotkeyKey,
};

const AppLogger _logger = AppLogger('hotkey');

/// One document for all actions, so «no combination» stays apart from
/// «nothing was ever said».
@Riverpod(keepAlive: true)
class HotkeysController extends _$HotkeysController {
  @override
  Map<HotkeyAction, Hotkey?> build() => decodeHotkeys(
    ref.watch(sharedPreferencesProvider).getString(_hotkeysKey),
  );

  /// Null leaves [action] answering no keyboard combination at all. The newest
  /// assignment wins: whatever held [hotkey] loses it and is returned, so the
  /// screen can name it. The system-wide one is [globalHotkeyAction].
  Future<HotkeyAction?> set(HotkeyAction action, Hotkey? hotkey) async {
    if (hotkey != null && hotkeyProblem(hotkey, global: false) != null) {
      return null;
    }
    final holder = hotkey == null ? null : _holderOf(hotkey, except: action);
    await _write(<HotkeyAction, Hotkey?>{
      ...state,
      action: hotkey,
      ?holder: null,
    });
    final global = ref.read(globalHotkeyControllerProvider);
    if (hotkey == null || hotkey != global || action == globalHotkeyAction) {
      return holder;
    }
    await ref.read(globalHotkeyControllerProvider.notifier).set(null);
    return globalHotkeyAction;
  }

  /// Takes [hotkey] from the row the system would no longer let it reach. The
  /// tunnel's own row keeps it: both do the same.
  Future<HotkeyAction?> release(Hotkey hotkey) async {
    final holder = _holderOf(hotkey, except: globalHotkeyAction);
    if (holder != null) await _write({...state, holder: null});
    return holder;
  }

  Future<HotkeyAction?> reset(HotkeyAction action) =>
      set(action, defaultHotkeys[action]);

  Future<void> resetAll() => _write(defaultHotkeys);

  HotkeyAction? _holderOf(Hotkey hotkey, {required HotkeyAction except}) {
    for (final entry in state.entries) {
      if (entry.key != except && entry.value == hotkey) return entry.key;
    }
    return null;
  }

  Future<void> _write(Map<HotkeyAction, Hotkey?> hotkeys) async {
    state = Map<HotkeyAction, Hotkey?>.unmodifiable(hotkeys);
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_hotkeysKey, encodeHotkeys(hotkeys));
  }
}

/// None by default: a registration takes the combination away from every
/// other application on the machine.
@Riverpod(keepAlive: true)
class GlobalHotkeyController extends _$GlobalHotkeyController {
  @override
  Hotkey? build() {
    final stored = ref
        .watch(sharedPreferencesProvider)
        .getString(_globalHotkeyKey);
    return stored == null || stored.isEmpty ? null : decodeHotkey(stored);
  }

  /// Called once, by whoever listens for the press. A combination that no
  /// longer registers is dropped.
  Future<void> apply() async {
    final hotkey = state;
    if (hotkey == null) return;
    if (!await ref.read(globalHotkeyChannelProvider).register(hotkey)) {
      _logger.warning('The system no longer gives up ${hotkey.label}');
      await _write(null);
    }
  }

  /// Null takes the registration away. Not given is the system refusing: the
  /// one before is asked for again and stays where the system gives it back.
  /// The holder is the row of the window that lost [hotkey] to it.
  Future<({bool given, HotkeyAction? holder})> set(Hotkey? hotkey) async {
    if (hotkey != null && hotkeyProblem(hotkey, global: true) != null) {
      return (given: false, holder: null);
    }
    final channel = ref.read(globalHotkeyChannelProvider);
    if (!await channel.register(hotkey) && hotkey != null) {
      final previous = state;
      if (previous == null || !await channel.register(previous)) {
        await _write(null);
      }
      return (given: false, holder: null);
    }
    await _write(hotkey);
    return (
      given: true,
      holder: hotkey == null
          ? null
          : await ref.read(hotkeysControllerProvider.notifier).release(hotkey),
    );
  }

  Future<void> _write(Hotkey? hotkey) async {
    state = hotkey;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(
          _globalHotkeyKey,
          hotkey == null ? '' : encodeHotkey(hotkey),
        );
  }
}
