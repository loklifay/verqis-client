import 'package:material_ui/material_ui.dart';

import '../../../domain/settings/modal_look.dart';

/// The modal look carried by the theme, so a route pushed above the screen
/// reads it without reaching for the settings store.
@immutable
final class AppModals extends ThemeExtension<AppModals> {
  const AppModals([this.look = const ModalLook()]);

  final ModalLook look;

  @override
  AppModals copyWith({ModalLook? look}) => AppModals(look ?? this.look);

  /// A skin is a choice, not a quantity: it switches halfway.
  @override
  AppModals lerp(AppModals? other, double t) =>
      other == null || t < 0.5 ? this : other;
}
