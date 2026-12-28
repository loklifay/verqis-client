import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/look_preferences.dart';
import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_stores.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/settings/connect_button_skin.dart';

part 'connect_button_look_providers.g.dart';

const String _skinKey = 'appearance.connectButtonSkin';

/// Chosen in the appearance, so a reset of the settings takes them.
const Set<String> connectButtonLookPreferenceKeys = <String>{
  _skinKey,
  connectButtonPictureKey,
};

@Riverpod(keepAlive: true)
class ConnectButtonSkinController extends _$ConnectButtonSkinController {
  @override
  ConnectButtonSkin build() => ref
      .watch(lookPreferencesProvider)
      .named(ConnectButtonSkin.values, _skinKey, ConnectButtonSkin.ring);

  Future<void> select(ConnectButtonSkin skin) {
    state = skin;
    return ref
        .read(sharedPreferencesProvider)
        .persistString(_skinKey, skin.name);
  }
}

/// The picture inside the button, stored among the icon pictures.
@Riverpod(keepAlive: true)
class ConnectButtonPictureController extends _$ConnectButtonPictureController {
  @override
  PictureIcon? build() => switch (ChosenIcon.parse(
    ref.watch(lookPreferencesProvider).getString(connectButtonPictureKey),
  )) {
    final PictureIcon picture => picture,
    _ => null,
  };

  Future<void> select(PictureIcon? picture) {
    state = picture;
    final preferences = ref.read(sharedPreferencesProvider);
    return picture == null
        ? preferences.forget(connectButtonPictureKey)
        : preferences.persistString(
            connectButtonPictureKey,
            picture.storedValue,
          );
  }
}
