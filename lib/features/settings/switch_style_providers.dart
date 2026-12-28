import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/settings/switch_style.dart';
import '../../app/theme/look_preferences.dart';

part 'switch_style_providers.g.dart';

/// Holds the skin's name, which the two looks before skins share with theirs.
const String _skinKey = 'appearance.switchStyle';
const String _shapeKey = 'appearance.switch.shape';
const String _trackKey = 'appearance.switch.track';
const String _filledKey = 'appearance.switch.filled';
const String _marksKey = 'appearance.switch.marks';
const String _thumbKey = 'appearance.switch.thumb';
const String _glowKey = 'appearance.switch.glow';

/// Chosen in the appearance, so a reset of the settings takes them.
const Set<String> switchStylePreferenceKeys = <String>{
  _skinKey,
  _shapeKey,
  _trackKey,
  _filledKey,
  _marksKey,
  _thumbKey,
  _glowKey,
};

@Riverpod(keepAlive: true)
class SwitchStyleController extends _$SwitchStyleController {
  @override
  SwitchStyle build() {
    final preferences = ref.watch(lookPreferencesProvider);
    const defaults = SwitchStyle();
    final fallback = defaults.custom;
    final named = preferences.named;

    return SwitchStyle(
      skin: named(SwitchSkin.values, _skinKey, defaults.skin),
      custom: SwitchLook(
        shape: named(SwitchShape.values, _shapeKey, fallback.shape),
        track: named(SwitchTrack.values, _trackKey, fallback.track),
        filled: preferences.getBool(_filledKey) ?? fallback.filled,
        marks: named(SwitchMarks.values, _marksKey, fallback.marks),
        thumb: named(SwitchThumb.values, _thumbKey, fallback.thumb),
        glow: preferences.getBool(_glowKey) ?? fallback.glow,
      ),
    );
  }

  Future<void> setSkin(SwitchSkin skin) async {
    state = SwitchStyle(skin: skin, custom: state.custom);
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_skinKey, skin.name);
  }

  /// Makes the look the user's own, starting from the one worn.
  Future<void> edit(SwitchLook Function(SwitchLook) change) async {
    state = state.edited(change);
    final look = state.custom;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistString(_skinKey, state.skin.name);
    await preferences.persistString(_shapeKey, look.shape.name);
    await preferences.persistString(_trackKey, look.track.name);
    await preferences.persistBool(_filledKey, look.filled);
    await preferences.persistString(_marksKey, look.marks.name);
    await preferences.persistString(_thumbKey, look.thumb.name);
    await preferences.persistBool(_glowKey, look.glow);
  }
}
