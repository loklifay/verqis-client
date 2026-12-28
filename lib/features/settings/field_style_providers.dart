import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/settings/field_style.dart';
import '../../app/theme/look_preferences.dart';

part 'field_style_providers.g.dart';

const String _fieldStyleKey = 'appearance.fieldStyle';

/// Chosen in the appearance, so a reset of the settings takes it.
const Set<String> fieldStylePreferenceKeys = <String>{_fieldStyleKey};

@Riverpod(keepAlive: true)
class FieldStyleController extends _$FieldStyleController {
  @override
  FieldStyle build() => ref
      .watch(lookPreferencesProvider)
      .named(FieldStyle.values, _fieldStyleKey, FieldStyle.plate);

  Future<void> set(FieldStyle style) {
    state = style;
    return ref
        .read(sharedPreferencesProvider)
        .persistString(_fieldStyleKey, style.name);
  }
}
