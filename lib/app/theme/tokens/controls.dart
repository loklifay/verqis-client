import 'package:material_ui/material_ui.dart';

import '../../../domain/settings/field_style.dart';
import '../../../domain/settings/switch_style.dart';

/// How the toggles and the text fields are drawn, carried by the theme so
/// every control reads it.
@immutable
final class AppControls extends ThemeExtension<AppControls> {
  const AppControls([
    this.switchLook = SwitchLook.rockerPreset,
    this.fieldStyle = FieldStyle.plate,
  ]);

  final SwitchLook switchLook;
  final FieldStyle fieldStyle;

  @override
  AppControls copyWith({SwitchLook? switchLook, FieldStyle? fieldStyle}) =>
      AppControls(switchLook ?? this.switchLook, fieldStyle ?? this.fieldStyle);

  /// A style is a choice, not a quantity: it switches halfway.
  @override
  AppControls lerp(AppControls? other, double t) =>
      other == null || t < 0.5 ? this : other;
}
