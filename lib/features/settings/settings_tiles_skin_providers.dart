import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/look_preferences.dart';
import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/settings/settings_tiles_skin.dart';

part 'settings_tiles_skin_providers.g.dart';

const String _skinKey = 'appearance.settingsTilesSkin';

/// Chosen in the appearance, so a reset of the settings takes it.
const Set<String> settingsTilesSkinPreferenceKeys = <String>{_skinKey};

@Riverpod(keepAlive: true)
class SettingsTilesSkinController extends _$SettingsTilesSkinController {
  @override
  SettingsTilesSkin build() {
    final stored = ref.watch(lookPreferencesProvider).getString(_skinKey);
    return SettingsTilesSkin.values.asNameMap()[stored] ??
        SettingsTilesSkin.panel;
  }

  Future<void> set(SettingsTilesSkin skin) {
    state = skin;
    return ref
        .read(sharedPreferencesProvider)
        .persistString(_skinKey, skin.name);
  }
}
